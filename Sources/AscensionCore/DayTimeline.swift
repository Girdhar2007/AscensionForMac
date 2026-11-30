import Foundation

/// One 15- or 30-minute cell on the day timeline.
public struct TimelineBlock: Identifiable, Sendable {
    public enum State: Sendable { case tracked, breakOnly, untracked, future }

    public var id: Int
    public var start: Date
    public var end: Date
    public var state: State
    /// Tag with the most work seconds in the block.
    public var tagID: UUID?
    public var workSeconds: TimeInterval
    public var breakSeconds: TimeInterval
    /// Time-weighted focus rating (1–5) of the work in the block, if rated.
    public var focus: Double?
    public var interruptions: [Interruption]
    public var notes: [Note]
    public var sessionIDs: [UUID]
    /// Tag of the planned block covering this cell, if any (drawn as an outline behind the actual).
    public var plannedTagID: UUID?
    public var isPlanned = false
    public var pauses = 0
    public var appSwitches = 0
    /// 2+ pauses, or more app switches than the threshold.
    public var highFriction = false
}

public enum DayTimeline {
    public static func blocks(range: DateInterval, blockMinutes: Int, sessions: [Session], segments: [Segment],
                              interruptions: [Interruption], notes: [Note], now: Date, planned: [PlannedBlock] = [],
                              samples: [ActivitySample] = [], frictionPauses: Int = 2,
                              frictionSwitches: Int = 12) -> [TimelineBlock] {
        let sessionByID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        let step = Double(max(5, blockMinutes) * 60)
        var blocks: [TimelineBlock] = []
        var start = range.start
        var index = 0
        while start < range.end {
            let end = min(start.addingTimeInterval(step), range.end)
            let cell = DateInterval(start: start, end: end)
            var work: TimeInterval = 0, rest: TimeInterval = 0, other: TimeInterval = 0
            var byTag: [UUID?: TimeInterval] = [:]
            var focusWeighted = 0.0, focusWeight = 0.0
            var ids: [UUID] = []
            for seg in segments {
                guard let c = Metrics.clip(seg, to: cell, now: now) else { continue }
                let length = c.end.timeIntervalSince(c.start)
                let session = sessionByID[seg.sessionID]
                switch seg.kind {
                case .work, .overtime:
                    work += length
                    byTag[session?.primaryTagID, default: 0] += length
                    if let f = session?.focus { focusWeighted += Double(f) * length; focusWeight += length }
                case .breakTime: rest += length
                case .pause: other += length
                case .idle: break
                }
                if seg.kind != .idle, !ids.contains(seg.sessionID) { ids.append(seg.sessionID) }
            }
            let state: TimelineBlock.State =
                start >= now ? .future :
                work > 0 ? .tracked :
                rest > 0 ? .breakOnly :
                other > 0 ? .tracked : .untracked
            let pauses = segments.filter { $0.kind == .pause && cell.contains($0.start) && $0.start < end }.count
            let cellSamples = samples.filter { $0.at >= start && $0.at < end }
            let switches = FocusPurity.switches(cellSamples)
            // Thresholds are per 15 minutes.
            let switchLimit = Double(frictionSwitches) * step / 900
            let plan = planned.first { $0.start < end && $0.end > start }
            blocks.append(TimelineBlock(
                id: index, start: start, end: end, state: state,
                tagID: byTag.max { $0.value < $1.value }?.key ?? nil,
                workSeconds: work, breakSeconds: rest,
                focus: focusWeight > 0 ? focusWeighted / focusWeight : nil,
                interruptions: interruptions.filter { cell.contains($0.at) && $0.at < end },
                notes: notes.filter { $0.at >= start && $0.at < end },
                sessionIDs: ids, plannedTagID: plan?.tagID, isPlanned: plan != nil, pauses: pauses,
                appSwitches: switches,
                highFriction: work > 0 && (pauses >= frictionPauses || Double(switches) > switchLimit)))
            start = end
            index += 1
        }
        return blocks
    }
}
