import Foundation

/// A continuous stretch of work inside one session.
public struct WorkStretch: Equatable, Sendable {
    public var sessionID: UUID
    public var start: Date
    public var end: Date
    public var workSeconds: TimeInterval
    public var interruptions: Int
}

public struct DaySummary: Sendable {
    public var focusSeconds: TimeInterval = 0
    public var breakSeconds: TimeInterval = 0
    public var overtimeSeconds: TimeInterval = 0
    public var untrackedSeconds: TimeInterval = 0
    public var secondsByTag: [UUID?: TimeInterval] = [:]
    public var sessionsTotal = 0
    public var sessionsCompleted = 0
    public var deepBlocks = 0
    /// Share of work minutes in uninterrupted stretches of 25+ minutes.
    public var deepRatio: Double?
    /// Time-weighted average of the post-session focus rating.
    public var focusQuality: Double?
    public var selfInterruptions = 0
    public var externalInterruptions = 0

    /// Interruptions per focused hour.
    public var fragmentation: Double? {
        focusSeconds >= 600 ? Double(selfInterruptions + externalInterruptions) / (focusSeconds / 3600) : nil
    }
    public var completionRate: Double? {
        sessionsTotal > 0 ? Double(sessionsCompleted) / Double(sessionsTotal) : nil
    }
}

public enum Metrics {
    public static let maxPauseInDeepBlock: TimeInterval = 120
    public static let deepRatioMinimum: TimeInterval = 25 * 60

    /// Clips a segment to `interval`; nil if it falls outside.
    static func clip(_ seg: Segment, to interval: DateInterval, now: Date) -> (start: Date, end: Date)? {
        let start = max(seg.start, interval.start)
        let end = min(seg.end ?? now, interval.end)
        return end > start ? (start, end) : nil
    }

    /// Stretches joined across pauses of up to 2 minutes; idle, breaks and longer pauses end them.
    public static func deepStretches(segments: [Segment], interruptions: [Interruption], now: Date) -> [WorkStretch] {
        stretches(segments: segments, interruptions: interruptions, now: now) { seg, length in
            seg.kind == .pause && length <= maxPauseInDeepBlock
        }
    }

    /// Stretches broken by any pause, idle gap, break or logged interruption.
    public static func uninterruptedStretches(segments: [Segment], interruptions: [Interruption], now: Date) -> [WorkStretch] {
        let raw = stretches(segments: segments, interruptions: [], now: now) { _, _ in false }
        // Split further at each logged interruption.
        var result: [WorkStretch] = []
        for s in raw {
            let cuts = interruptions.filter { $0.sessionID == s.sessionID && $0.at > s.start && $0.at < s.end }.map(\.at).sorted()
            var start = s.start
            for cut in cuts + [s.end] {
                result.append(WorkStretch(sessionID: s.sessionID, start: start, end: cut,
                                          workSeconds: cut.timeIntervalSince(start), interruptions: 0))
                start = cut
            }
        }
        return result
    }

    private static func stretches(segments: [Segment], interruptions: [Interruption], now: Date,
                                  bridges: (Segment, TimeInterval) -> Bool) -> [WorkStretch] {
        var result: [WorkStretch] = []
        let bySession = Dictionary(grouping: segments, by: \.sessionID)
        for (sessionID, segs) in bySession {
            var current: WorkStretch?
            func flush() {
                if var c = current {
                    c.interruptions = interruptions.filter { $0.sessionID == sessionID && $0.at >= c.start && $0.at <= c.end }.count
                    result.append(c)
                }
                current = nil
            }
            for seg in segs.sorted(by: { $0.start < $1.start }) {
                let length = seg.duration(now: now)
                let end = seg.end ?? now
                if seg.kind.isWork {
                    if var c = current, seg.start.timeIntervalSince(c.end) < 1 {
                        c.end = end
                        c.workSeconds += length
                        current = c
                    } else {
                        flush()
                        current = WorkStretch(sessionID: sessionID, start: seg.start, end: end, workSeconds: length, interruptions: 0)
                    }
                } else if current != nil, bridges(seg, length) {
                    current?.end = end
                } else {
                    flush()
                }
            }
            flush()
        }
        return result.sorted { $0.start < $1.start }
    }

    public static func summary(interval: DateInterval, workingWindow: DateInterval?, sessions: [Session],
                               segments: [Segment], interruptions: [Interruption], settings: AppSettings,
                               now: Date) -> DaySummary {
        var sum = DaySummary()
        let sessionByID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        var focusWeighted = 0.0, focusWeight = 0.0

        for seg in segments {
            guard let c = clip(seg, to: interval, now: now) else { continue }
            let length = c.end.timeIntervalSince(c.start)
            switch seg.kind {
            case .work, .overtime:
                sum.focusSeconds += length
                if seg.kind == .overtime { sum.overtimeSeconds += length }
                let session = sessionByID[seg.sessionID]
                // A block's time counts toward every tag on it.
                let ids = session?.allTagIDs ?? []
                if ids.isEmpty { sum.secondsByTag[nil, default: 0] += length }
                for id in ids { sum.secondsByTag[id, default: 0] += length }
                if let f = session?.focus { focusWeighted += Double(f) * length; focusWeight += length }
            case .breakTime:
                sum.breakSeconds += length
            default:
                break
            }
        }
        if focusWeight > 0 { sum.focusQuality = focusWeighted / focusWeight }

        let timed = sessions.filter { $0.source == .timer && $0.outcome != .running && interval.contains($0.start) }
        sum.sessionsTotal = timed.count
        sum.sessionsCompleted = timed.filter { $0.outcome == .completed }.count

        let inRange = interruptions.filter { interval.contains($0.at) }
        sum.selfInterruptions = inRange.filter { $0.kind == .selfInitiated }.count
        sum.externalInterruptions = inRange.filter { $0.kind == .external }.count

        let deepMinimum = Double(settings.deepBlockMinutes * 60)
        sum.deepBlocks = deepStretches(segments: segments, interruptions: interruptions, now: now)
            .filter { interval.contains($0.start) && $0.workSeconds >= deepMinimum && $0.interruptions <= 1 }.count

        if sum.focusSeconds > 0 {
            let deep = uninterruptedStretches(segments: segments, interruptions: interruptions, now: now)
                .filter { $0.workSeconds >= deepRatioMinimum }
                .reduce(0.0) { total, s in
                    let start = max(s.start, interval.start), end = min(s.end, interval.end)
                    return total + max(0, end.timeIntervalSince(start))
                }
            sum.deepRatio = min(1, deep / sum.focusSeconds)
        }

        if let window = workingWindow, now > window.start {
            let elapsed = DateInterval(start: window.start, end: min(now, window.end))
            let covered = coveredSeconds(segments: segments, in: elapsed, now: now)
            sum.untrackedSeconds = max(0, elapsed.duration - covered)
        }
        return sum
    }

    /// Seconds of `interval` covered by tracked segments (work, overtime, breaks, pauses), overlaps merged.
    public static func coveredSeconds(segments: [Segment], in interval: DateInterval, now: Date) -> TimeInterval {
        let spans = segments.filter { $0.kind != .idle }
            .compactMap { clip($0, to: interval, now: now) }
            .sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var cursor = interval.start
        for s in spans where s.end > cursor {
            total += s.end.timeIntervalSince(max(s.start, cursor))
            cursor = s.end
        }
        return total
    }

    /// Walks up the hierarchy to the top-level tag.
    public static func rootTagID(_ id: UUID?, tags: [Tag]) -> UUID? {
        guard var current = id else { return nil }
        let byID = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        var seen: Set<UUID> = []
        while let parent = byID[current]?.parentID, !seen.contains(parent) {
            seen.insert(current)
            current = parent
        }
        return current
    }
}
