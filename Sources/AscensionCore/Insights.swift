import Foundation

public enum HeatMetric: String, CaseIterable, Sendable {
    case focusMinutes = "Focus minutes"
    case focusQuality = "Focus quality"
    case completionRate = "Completion rate"
}

public struct HeatCell: Identifiable, Sendable {
    public var id: Int { weekday * 24 + hour }
    /// 0 = first day of the week.
    public var weekday: Int
    /// Clock hour, 0–23.
    public var hour: Int
    public var value: Double?
    public var n: Int
}

public struct DayStat: Identifiable, Sendable {
    public var id: Date { day }
    public var day: Date
    public var focusSeconds: TimeInterval
    public var deepBlocks: Int
    public var sessionsCompleted: Int
    public var sessionsTotal: Int
    public var focusQuality: Double?
    /// 7-day trailing averages.
    public var deepBlocksAvg7: Double
    public var focusSecondsAvg7: Double
}

public struct WeekTagHours: Identifiable, Sendable {
    public var id: String { "\(weekStart.timeIntervalSince1970)-\(tagID?.uuidString ?? "none")" }
    public var weekStart: Date
    public var tagID: UUID?
    public var hours: Double
}

public struct HistogramBin: Identifiable, Sendable {
    public var id: Int { lower }
    public var lower: Int
    public var upper: Int?
    public var count: Int
    public var label: String { upper.map { "\(lower)–\($0)" } ?? "\(lower)+" }
}

public struct HourRate: Identifiable, Sendable {
    public var id: Int { hour }
    public var hour: Int
    public var n: Int
    public var completionRate: Double?
    public var medianFocus: Double?
}

public struct BreakStats: Sendable {
    public var workMinutes: Double = 0
    public var breakMinutes: Double = 0
    public var overtimeMinutes: Double = 0
    public var plannedBreaks = 0
    public var breaksTaken = 0
    public var longestRunWithoutBreakMinutes: Double = 0
    public var ratio: Double? { workMinutes > 0 ? breakMinutes / workMinutes : nil }
    public var adherence: Double? { plannedBreaks > 0 ? Double(breaksTaken) / Double(plannedBreaks) : nil }
}

public struct FatigueBucket: Identifiable, Sendable {
    public var id: Int { lower }
    /// Minutes of work since the last break, at the session's start.
    public var lower: Int
    public var upper: Int?
    public var n: Int
    public var meanFocus: Double?
    public var completionRate: Double?
    public var label: String { upper.map { "\(lower)–\($0) min" } ?? "\(lower)+ min" }
}

public struct PlanVsActual: Identifiable, Sendable {
    public var id: UUID { planned.id }
    public var planned: PlannedBlock
    /// Work seconds on the planned tag inside the planned window.
    public var onPlanSeconds: TimeInterval
    /// Work seconds on anything inside the planned window.
    public var actualSeconds: TimeInterval
    /// Minutes from the planned start to the first session on that tag (negative = early).
    public var startDelayMinutes: Double?
}

public struct PlanStats: Sendable {
    public var blocks: [PlanVsActual]
    public var plannedMinutes: Double
    public var adherence: Double?
    public var medianStartDelay: Double?
}

public struct InsightCard: Identifiable, Hashable, Codable, Sendable {
    public var id: String { title }
    public var title: String
    public var detail: String
    public var n: Int
}

public struct WeeklyReport: Sendable {
    public var week: DateInterval
    public var focusHours: Double
    public var hoursByTag: [(tagID: UUID?, hours: Double)]
    public var deepBlocks: Int
    public var completionRate: Double?
    public var bestDay: (day: Date, hours: Double)?
    public var worstDay: (day: Date, hours: Double)?
    public var topInterruptions: [(reason: String, count: Int)]
    public var selfInterruptions: Int
    public var externalInterruptions: Int
    /// 4-week averages for comparison.
    public var avgFocusHours: Double
    public var avgDeepBlocks: Double
    public var avgCompletionRate: Double?
    public var goals: [(goal: Goal, progress: GoalProgress)]
}

public enum Insights {
    // MARK: Splitting

    /// Work segment pieces split at clock-hour boundaries.
    static func hourPieces(_ segments: [Segment], in interval: DateInterval, now: Date, calendar: Calendar)
        -> [(sessionID: UUID, start: Date, seconds: TimeInterval)] {
        var result: [(UUID, Date, TimeInterval)] = []
        for seg in segments where seg.kind.isWork {
            guard let c = Metrics.clip(seg, to: interval, now: now) else { continue }
            var cursor = c.start
            while cursor < c.end {
                let nextHour = calendar.nextDate(after: cursor, matching: DateComponents(minute: 0, second: 0),
                                                 matchingPolicy: .nextTime) ?? c.end
                let pieceEnd = min(nextHour, c.end)
                result.append((seg.sessionID, cursor, pieceEnd.timeIntervalSince(cursor)))
                cursor = pieceEnd
            }
        }
        return result
    }

    static func weekdayIndex(_ day: Date, clock: DayClock, weekStartsOn: Int) -> Int {
        (clock.calendar.component(.weekday, from: day) - weekStartsOn + 7) % 7
    }

    // MARK: Heatmap

    public static func heatmap(_ metric: HeatMetric, range: DateInterval, activity: Activity, clock: DayClock,
                               weekStartsOn: Int, now: Date) -> [HeatCell] {
        var sums = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var weights = sums
        var counts = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        let cal = clock.calendar
        let sessionByID = Dictionary(uniqueKeysWithValues: activity.sessions.map { ($0.id, $0) })
        switch metric {
        case .focusMinutes, .focusQuality:
            for piece in hourPieces(activity.segments, in: range, now: now, calendar: cal) {
                let w = weekdayIndex(clock.dayDate(for: piece.start), clock: clock, weekStartsOn: weekStartsOn)
                let h = cal.component(.hour, from: piece.start)
                if metric == .focusMinutes {
                    sums[w][h] += piece.seconds / 60
                    counts[w][h] += 1
                } else if let f = sessionByID[piece.sessionID]?.focus {
                    sums[w][h] += Double(f) * piece.seconds
                    weights[w][h] += piece.seconds
                    counts[w][h] += 1
                }
            }
        case .completionRate:
            for s in activity.sessions where s.source == .timer && s.outcome != .running && range.contains(s.start) {
                let w = weekdayIndex(clock.dayDate(for: s.start), clock: clock, weekStartsOn: weekStartsOn)
                let h = cal.component(.hour, from: s.start)
                counts[w][h] += 1
                if s.outcome == .completed { sums[w][h] += 1 }
            }
        }
        let weeks = max(1, range.duration / (7 * 86400))
        var cells: [HeatCell] = []
        for w in 0..<7 {
            for h in 0..<24 {
                let value: Double? = switch metric {
                case .focusMinutes: sums[w][h] / weeks
                case .focusQuality: weights[w][h] > 0 ? sums[w][h] / weights[w][h] : nil
                case .completionRate: counts[w][h] > 0 ? sums[w][h] / Double(counts[w][h]) : nil
                }
                cells.append(HeatCell(weekday: w, hour: h, value: value, n: counts[w][h]))
            }
        }
        return cells
    }

    /// Sessions with work in a heatmap cell, for drill-down.
    public static func sessions(inCell cell: HeatCell, range: DateInterval, activity: Activity, clock: DayClock,
                                weekStartsOn: Int, now: Date) -> [Session] {
        let pieces = hourPieces(activity.segments, in: range, now: now, calendar: clock.calendar).filter {
            weekdayIndex(clock.dayDate(for: $0.start), clock: clock, weekStartsOn: weekStartsOn) == cell.weekday
                && clock.calendar.component(.hour, from: $0.start) == cell.hour
        }
        let ids = Set(pieces.map(\.sessionID))
        return activity.sessions.filter { ids.contains($0.id) }.sorted { $0.start > $1.start }
    }

    // MARK: Daily & weekly

    public static func dailyStats(days: [Date], activity: Activity, settings: AppSettings, clock: DayClock, now: Date) -> [DayStat] {
        let segsByDay = Dictionary(grouping: activity.segments) { clock.dayDate(for: $0.start) }
        let sessionsByDay = Dictionary(grouping: activity.sessions) { clock.dayDate(for: $0.start) }
        let intsByDay = Dictionary(grouping: activity.interruptions) { clock.dayDate(for: $0.at) }
        var stats: [DayStat] = []
        for day in days {
            let interval = clock.interval(forDay: day)
            let sum = Metrics.summary(interval: interval, workingWindow: nil, sessions: activity.sessions,
                                      segments: segsByDay[day] ?? [], interruptions: intsByDay[day] ?? [],
                                      settings: settings, now: now)
            let timed = (sessionsByDay[day] ?? []).filter { $0.source == .timer && $0.outcome != .running }
            stats.append(DayStat(day: day, focusSeconds: sum.focusSeconds, deepBlocks: sum.deepBlocks,
                                 sessionsCompleted: timed.filter { $0.outcome == .completed }.count,
                                 sessionsTotal: timed.count, focusQuality: sum.focusQuality,
                                 deepBlocksAvg7: 0, focusSecondsAvg7: 0))
        }
        for i in stats.indices {
            let window = stats[max(0, i - 6)...i]
            stats[i].deepBlocksAvg7 = Double(window.reduce(0) { $0 + $1.deepBlocks }) / Double(window.count)
            stats[i].focusSecondsAvg7 = window.reduce(0) { $0 + $1.focusSeconds } / Double(window.count)
        }
        return stats
    }

    public static func weeklyTagHours(weeks: [DateInterval], activity: Activity, tags: [Tag], now: Date) -> [WeekTagHours] {
        let sessionByID = Dictionary(uniqueKeysWithValues: activity.sessions.map { ($0.id, $0) })
        var result: [WeekTagHours] = []
        for week in weeks {
            var byTag: [UUID?: Double] = [:]
            for seg in activity.segments where seg.kind.isWork {
                guard let c = Metrics.clip(seg, to: week, now: now) else { continue }
                let ids = sessionByID[seg.sessionID]?.allTagIDs ?? []
                let roots = ids.isEmpty ? [nil] : Array(Set(ids.map { Metrics.rootTagID($0, tags: tags) }))
                for root in roots { byTag[root, default: 0] += c.end.timeIntervalSince(c.start) / 3600 }
            }
            for (tag, hours) in byTag { result.append(WeekTagHours(weekStart: week.start, tagID: tag, hours: hours)) }
        }
        return result
    }

    // MARK: Distributions

    public static func sessionLengths(activity: Activity, now: Date, binMinutes: Int = 10, maxMinutes: Int = 120) -> [HistogramBin] {
        let work = workBySession(activity.segments, now: now)
        var bins = stride(from: 0, to: maxMinutes, by: binMinutes).map { HistogramBin(lower: $0, upper: $0 + binMinutes, count: 0) }
        bins.append(HistogramBin(lower: maxMinutes, upper: nil, count: 0))
        for s in activity.sessions where s.outcome != .running {
            let minutes = (work[s.id] ?? 0) / 60
            guard minutes >= 1 else { continue }
            let i = min(bins.count - 1, Int(minutes) / binMinutes)
            bins[i].count += 1
        }
        return bins
    }

    public static func byHour(sessions: [Session], calendar: Calendar) -> [HourRate] {
        let timed = sessions.filter { $0.source == .timer && $0.outcome != .running }
        let grouped = Dictionary(grouping: timed) { calendar.component(.hour, from: $0.start) }
        return (0..<24).map { h in
            let s = grouped[h] ?? []
            return HourRate(hour: h, n: s.count,
                            completionRate: s.isEmpty ? nil : Double(s.filter { $0.outcome == .completed }.count) / Double(s.count),
                            medianFocus: Planning.median(s.compactMap { $0.focus.map(Double.init) }))
        }
    }

    /// Best hours by median focus and completion, only once an hour has `minSessions`.
    public static func peakHours(sessions: [Session], calendar: Calendar, minSessions: Int = 20) -> [HourRate] {
        byHour(sessions: sessions, calendar: calendar)
            .filter { $0.n >= minSessions && $0.medianFocus != nil }
            .sorted { score($0) > score($1) }
    }

    static func score(_ h: HourRate) -> Double { ((h.medianFocus ?? 3) - 1) / 4 + (h.completionRate ?? 0) }

    // MARK: Breaks & fatigue

    static func workBySession(_ segments: [Segment], now: Date) -> [UUID: TimeInterval] {
        Dictionary(grouping: segments.filter { $0.kind.isWork }, by: \.sessionID)
            .mapValues { $0.reduce(0) { $0 + $1.duration(now: now) } }
    }

    public static func breakStats(activity: Activity, clock: DayClock, now: Date) -> BreakStats {
        var b = BreakStats()
        let segsBySession = Dictionary(grouping: activity.segments, by: \.sessionID)
        for seg in activity.segments {
            let minutes = seg.duration(now: now) / 60
            switch seg.kind {
            case .work: b.workMinutes += minutes
            case .overtime: b.workMinutes += minutes; b.overtimeMinutes += minutes
            case .breakTime: b.breakMinutes += minutes
            default: break
            }
        }
        for s in activity.sessions where s.source == .timer && s.outcome == .completed {
            b.plannedBreaks += 1
            if (segsBySession[s.id] ?? []).contains(where: { $0.kind == .breakTime && $0.duration(now: now) >= 60 }) {
                b.breaksTaken += 1
            }
        }
        for (_, runs) in workRuns(activity: activity, clock: clock, now: now) {
            b.longestRunWithoutBreakMinutes = max(b.longestRunWithoutBreakMinutes, runs.map(\.self).max() ?? 0)
        }
        return b
    }

    /// Per day, minutes of work in each run between rests (a break of 3+ minutes or a 15+ minute gap).
    static func workRuns(activity: Activity, clock: DayClock, now: Date) -> [Date: [Double]] {
        var result: [Date: [Double]] = [:]
        let byDay = Dictionary(grouping: activity.segments) { clock.dayDate(for: $0.start) }
        for (day, segs) in byDay {
            var runs: [Double] = [], current = 0.0
            var lastEnd: Date?
            for seg in segs.sorted(by: { $0.start < $1.start }) {
                if let le = lastEnd, seg.start.timeIntervalSince(le) >= 15 * 60 { runs.append(current); current = 0 }
                if seg.kind.isWork { current += seg.duration(now: now) / 60 }
                if seg.kind == .breakTime || seg.kind == .idle, seg.duration(now: now) >= 180 { runs.append(current); current = 0 }
                lastEnd = max(lastEnd ?? seg.start, seg.end ?? now)
            }
            runs.append(current)
            result[day] = runs
        }
        return result
    }

    /// Focus rating and completion against minutes worked since the last rest.
    public static func fatigueCurve(activity: Activity, clock: DayClock, now: Date) -> [FatigueBucket] {
        let edges = [0, 30, 60, 90, 120]
        var buckets = edges.enumerated().map { i, lower in
            FatigueBucket(lower: lower, upper: i + 1 < edges.count ? edges[i + 1] : nil, n: 0)
        }
        var focusSums = Array(repeating: 0.0, count: buckets.count), focusN = Array(repeating: 0, count: buckets.count)
        var completed = Array(repeating: 0, count: buckets.count)
        let byDay = Dictionary(grouping: activity.segments) { clock.dayDate(for: $0.start) }
        for s in activity.sessions where s.source == .timer && s.outcome != .running {
            let segs = (byDay[clock.dayDate(for: s.start)] ?? []).filter { $0.start < s.start }.sorted { $0.start < $1.start }
            var since = 0.0
            var lastEnd: Date?
            for seg in segs {
                if let le = lastEnd, seg.start.timeIntervalSince(le) >= 15 * 60 { since = 0 }
                if seg.kind.isWork { since += (min(seg.end ?? now, s.start).timeIntervalSince(seg.start)) / 60 }
                if seg.kind == .breakTime || seg.kind == .idle, seg.duration(now: now) >= 180 { since = 0 }
                lastEnd = seg.end ?? now
            }
            if let le = lastEnd, s.start.timeIntervalSince(le) >= 15 * 60 { since = 0 }
            let i = min(buckets.count - 1, edges.lastIndex { Double($0) <= since } ?? 0)
            buckets[i].n += 1
            if s.outcome == .completed { completed[i] += 1 }
            if let f = s.focus { focusSums[i] += Double(f); focusN[i] += 1 }
        }
        for i in buckets.indices {
            buckets[i].meanFocus = focusN[i] > 0 ? focusSums[i] / Double(focusN[i]) : nil
            buckets[i].completionRate = buckets[i].n > 0 ? Double(completed[i]) / Double(buckets[i].n) : nil
        }
        return buckets
    }

    /// Minutes between each break's planned end and the next session's start (same day).
    public static func transitionDrift(activity: Activity, settings: AppSettings, clock: DayClock, now: Date) -> [Double] {
        let sessions = activity.sessions.sorted { $0.start < $1.start }
        let segsBySession = Dictionary(grouping: activity.segments, by: \.sessionID)
        var drifts: [Double] = []
        for (s, next) in zip(sessions, sessions.dropFirst()) {
            guard let br = segsBySession[s.id]?.first(where: { $0.kind == .breakTime }),
                  clock.dayKey(for: br.start) == clock.dayKey(for: next.start) else { continue }
            let preset = settings.preset(named: s.presetName)
            let planned = preset.mode == .flowtime
                ? max(60, (workBySession(segsBySession[s.id] ?? [], now: now)[s.id] ?? 0) / Double(max(1, settings.flowtimeBreakDivisor)))
                : Double(preset.shortBreakMinutes * 60)
            let plannedEnd = br.start.addingTimeInterval(planned)
            let drift = next.start.timeIntervalSince(plannedEnd) / 60
            if drift > -30, drift < 120 { drifts.append(drift) }
        }
        return drifts
    }

    // MARK: Plans

    public static func planStats(planned: [PlannedBlock], activity: Activity, tags: [Tag], now: Date) -> PlanStats {
        let sessionByID = Dictionary(uniqueKeysWithValues: activity.sessions.map { ($0.id, $0) })
        var blocks: [PlanVsActual] = []
        var plannedMinutes = 0.0, onPlan = 0.0
        for p in planned where p.start < now {
            let tagSet = p.tagID.map { GoalMath.expand([$0], tags: tags) }
            var onTag = 0.0, any = 0.0
            for seg in activity.segments where seg.kind.isWork {
                guard let c = Metrics.clip(seg, to: p.interval, now: now) else { continue }
                let length = c.end.timeIntervalSince(c.start)
                any += length
                let tag = sessionByID[seg.sessionID]?.primaryTagID
                if tagSet == nil || tag.map({ tagSet!.contains($0) }) == true { onTag += length }
            }
            let first = activity.sessions.filter { s in
                s.start >= p.start.addingTimeInterval(-15 * 60) && s.start < p.end
                    && (tagSet == nil || s.primaryTagID.map { tagSet!.contains($0) } == true)
            }.min { $0.start < $1.start }
            let elapsedPlan = min(now, p.end).timeIntervalSince(p.start)
            plannedMinutes += elapsedPlan / 60
            onPlan += onTag / 60
            blocks.append(PlanVsActual(planned: p, onPlanSeconds: onTag, actualSeconds: any,
                                       startDelayMinutes: first.map { $0.start.timeIntervalSince(p.start) / 60 }))
        }
        return PlanStats(blocks: blocks, plannedMinutes: plannedMinutes,
                         adherence: plannedMinutes > 0 ? min(1, onPlan / plannedMinutes) : nil,
                         medianStartDelay: Planning.median(blocks.compactMap(\.startDelayMinutes)))
    }

    // MARK: Rule-based insights

    /// Patterns with their sample sizes. Empty until `settings.insightMinDays` of history exist.
    public static func rules(activity: Activity, settings: AppSettings, clock: DayClock, tags: [Tag],
                             estimate: EstimateStats?, now: Date) -> [InsightCard] {
        guard let first = activity.sessions.map(\.start).min(),
              now.timeIntervalSince(first) >= Double(settings.insightMinDays) * 86400 else { return [] }
        var cards: [InsightCard] = []
        let cal = clock.calendar
        let timed = activity.sessions.filter { $0.source == .timer && $0.outcome != .running }
        func rate(_ s: [Session]) -> Double { Double(s.filter { $0.outcome == .completed }.count) / Double(max(1, s.count)) }
        func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

        let morning = timed.filter { cal.component(.hour, from: $0.start) < 12 }
        let afternoon = timed.filter { cal.component(.hour, from: $0.start) >= 12 }
        if morning.count >= 8, afternoon.count >= 8, abs(rate(morning) - rate(afternoon)) >= 0.15 {
            let better = rate(morning) > rate(afternoon)
            cards.append(InsightCard(
                title: "You finish more \(better ? "morning" : "afternoon") sessions",
                detail: "Completion \(pct(rate(morning))) before noon vs \(pct(rate(afternoon))) after.",
                n: timed.count))
        }

        let ints = activity.interruptions
        if ints.count >= 10 {
            let selfShare = Double(ints.filter { $0.kind == .selfInitiated }.count) / Double(ints.count)
            if selfShare >= 0.6 || selfShare <= 0.4 {
                cards.append(InsightCard(
                    title: selfShare >= 0.6 ? "Most interruptions come from you" : "Most interruptions come from others",
                    detail: "\(pct(selfShare)) of interruptions were self-initiated.", n: ints.count))
            }
        }

        let pomo = timed.filter { $0.mode != .flowtime }, flow = timed.filter { $0.mode == .flowtime }
        if pomo.count >= 8, flow.count >= 8 {
            let fp = Planning.median(pomo.compactMap { $0.focus.map(Double.init) }) ?? 0
            let ff = Planning.median(flow.compactMap { $0.focus.map(Double.init) }) ?? 0
            if abs(fp - ff) >= 0.5 {
                cards.append(InsightCard(title: "Focus is higher with \(fp > ff ? "fixed intervals" : "Flowtime")",
                                         detail: String(format: "Median focus %.1f with fixed intervals vs %.1f with Flowtime.", fp, ff),
                                         n: pomo.count + flow.count))
            }
        }

        let stats = dailyStats(days: (0..<28).map { clock.addingDays(-$0, to: clock.dayDate(for: now)) }.reversed(),
                               activity: activity, settings: settings, clock: clock, now: now)
        var byWeekday: [Int: [Double]] = [:]
        for s in stats where s.focusSeconds > 0 { byWeekday[cal.component(.weekday, from: s.day), default: []].append(s.focusSeconds / 3600) }
        if let best = byWeekday.filter({ $0.value.count >= 2 }).max(by: { avg($0.value) < avg($1.value) }),
           byWeekday.count >= 3 {
            let name = DateFormatter().weekdaySymbols[best.key - 1]
            cards.append(InsightCard(title: "\(name)s are your strongest day",
                                     detail: String(format: "%.1f focused hours on average over the last 4 weeks.", avg(best.value)),
                                     n: best.value.count))
        }

        let thisWeek = stats.suffix(7).reduce(0) { $0 + $1.deepBlocks }
        let prior = stats.prefix(21).reduce(0) { $0 + $1.deepBlocks }
        if prior >= 3 {
            let priorAvg = Double(prior) / 3
            if abs(Double(thisWeek) - priorAvg) >= max(2, priorAvg * 0.3) {
                cards.append(InsightCard(title: "Deep blocks are \(Double(thisWeek) > priorAvg ? "up" : "down") this week",
                                         detail: String(format: "%d in the last 7 days vs %.1f a week before that.", thisWeek, priorAvg),
                                         n: thisWeek + prior))
            }
        }

        if let e = estimate, e.samples >= 5, let r = e.medianRatio, r >= 1.25 || r <= 0.8 {
            cards.append(InsightCard(title: r > 1 ? "Your estimates run optimistic" : "You tend to overestimate",
                                     detail: String(format: "Work takes %.1f× your estimate (median).", r), n: e.samples))
        }

        let fatigue = fatigueCurve(activity: activity, clock: clock, now: now)
        if let fresh = fatigue.first, fresh.n >= 5, let ff = fresh.meanFocus,
           let tired = fatigue.dropFirst(2).first(where: { $0.n >= 5 && ($0.meanFocus ?? 5) <= ff - 0.6 }) {
            cards.append(InsightCard(title: "Focus drops after about \(tired.lower) minutes without a break",
                                     detail: String(format: "Mean focus %.1f when fresh vs %.1f after %@.", ff, tired.meanFocus ?? 0, tired.label),
                                     n: fresh.n + tired.n))
        }

        if let peak = peakHours(sessions: activity.sessions, calendar: cal).first {
            cards.append(InsightCard(title: "Your peak hour is \(hourLabel(peak.hour))",
                                     detail: String(format: "Median focus %.1f and %@ completion in that hour.",
                                                    peak.medianFocus ?? 0, pct(peak.completionRate ?? 0)),
                                     n: peak.n))
        }
        return cards
    }

    static func avg(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }

    public static func hourLabel(_ h: Int) -> String {
        let suffix = h < 12 ? "am" : "pm"
        let h12 = h % 12 == 0 ? 12 : h % 12
        return "\(h12)\(suffix)"
    }

    // MARK: Planning suggestions

    /// Hardest tag into the peak window, admin-like work into the low window.
    public static func planningSuggestions(activity: Activity, tags: [Tag], calendar: Calendar) -> [InsightCard] {
        let hours = byHour(sessions: activity.sessions, calendar: calendar).filter { $0.n >= 5 && $0.medianFocus != nil }
        guard hours.count >= 3, let peak = hours.max(by: { score($0) < score($1) }),
              let low = hours.min(by: { score($0) < score($1) }), peak.hour != low.hour else { return [] }
        let rated = activity.sessions.filter { $0.focus != nil }
        // Admin-like work is shallow by nature; it goes in the low window, never the peak.
        let adminIDs = Set(tags.filter { $0.name.lowercased().contains("admin") }.map(\.id))
        let byRoot = Dictionary(grouping: rated) { Metrics.rootTagID($0.primaryTagID, tags: tags) }
            .filter { $0.value.count >= 5 && $0.key != nil && !adminIDs.contains($0.key!) }
        var cards: [InsightCard] = []
        if let hardest = byRoot.min(by: { avg($0.value.map { Double($0.focus!) }) < avg($1.value.map { Double($0.focus!) }) }),
           let tag = tags.first(where: { $0.id == hardest.key }) {
            cards.append(InsightCard(title: "Put \(tag.name) in your peak window",
                                     detail: "\(tag.name) has your lowest focus ratings; \(hourLabel(peak.hour)) is your best hour.",
                                     n: hardest.value.count + peak.n))
        }
        if let admin = tags.first(where: { $0.name.lowercased().contains("admin") }) {
            cards.append(InsightCard(title: "Do \(admin.name) at \(hourLabel(low.hour))",
                                     detail: "It's your lowest-focus hour, so save it for shallow work.", n: low.n))
        }
        return cards
    }
}

extension Store {
    public func weeklyReport(weekContaining date: Date, now: Date = Date()) -> WeeklyReport {
        let settings = self.settings
        let clock = DayClock(dayStartHour: settings.dayStartHour)
        let probe = Goal(title: "", period: .week)
        let week = GoalMath.periodInterval(probe, containing: date, clock: clock, weekStartsOn: settings.weekStartsOn)
        let tags = self.tags()
        let a = activity(in: week)
        let sum = Metrics.summary(interval: week, workingWindow: nil, sessions: a.sessions, segments: a.segments,
                                  interruptions: a.interruptions, settings: settings, now: min(now, week.end))
        var byRoot: [UUID?: Double] = [:]
        for (id, s) in sum.secondsByTag { byRoot[Metrics.rootTagID(id, tags: tags), default: 0] += s / 3600 }
        let days = GoalMath.days(in: week, clock: clock).filter { clock.interval(forDay: $0).start < now }
        let stats = Insights.dailyStats(days: days, activity: a, settings: settings, clock: clock, now: now)
        let active = stats.filter { !settings.restDays.contains(clock.calendar.component(.weekday, from: $0.day)) }
        let reasons = Dictionary(grouping: a.interruptions.compactMap { $0.reason?.lowercased() }, by: { $0 })
            .map { (reason: $0.key, count: $0.value.count) }.sorted { $0.count > $1.count }

        var focus4 = 0.0, deep4 = 0, done4 = 0, total4 = 0
        for i in 1...4 {
            let w = DateInterval(start: week.start.addingTimeInterval(-Double(i) * 7 * 86400), duration: 7 * 86400)
            let wa = activity(in: w)
            let s = Metrics.summary(interval: w, workingWindow: nil, sessions: wa.sessions, segments: wa.segments,
                                    interruptions: wa.interruptions, settings: settings, now: now)
            focus4 += s.focusSeconds / 3600
            deep4 += s.deepBlocks
            done4 += s.sessionsCompleted
            total4 += s.sessionsTotal
        }
        let goalProgress = goals().filter { $0.status == .active }.map { ($0, progress(of: $0, now: min(now, week.end.addingTimeInterval(-1)))) }
        return WeeklyReport(
            week: week, focusHours: sum.focusSeconds / 3600,
            hoursByTag: byRoot.map { (tagID: $0.key, hours: $0.value) }.sorted { $0.hours > $1.hours },
            deepBlocks: sum.deepBlocks, completionRate: sum.completionRate,
            bestDay: active.max { $0.focusSeconds < $1.focusSeconds }.map { ($0.day, $0.focusSeconds / 3600) },
            worstDay: active.min { $0.focusSeconds < $1.focusSeconds }.map { ($0.day, $0.focusSeconds / 3600) },
            topInterruptions: Array(reasons.prefix(3)),
            selfInterruptions: sum.selfInterruptions, externalInterruptions: sum.externalInterruptions,
            avgFocusHours: focus4 / 4, avgDeepBlocks: Double(deep4) / 4,
            avgCompletionRate: total4 > 0 ? Double(done4) / Double(total4) : nil,
            goals: goalProgress.map { (goal: $0.0, progress: $0.1) })
    }

    /// Whole days since the last session, or nil if there are none.
    public func daysSinceLastSession(now: Date = Date()) -> Int? {
        guard let last = (try? db.query("SELECT MAX(COALESCE(end, start)) AS t FROM session"))?.first?.date("t") else { return nil }
        return Int(now.timeIntervalSince(last) / 86400)
    }
}
