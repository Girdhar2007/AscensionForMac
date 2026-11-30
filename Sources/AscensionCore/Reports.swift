import Foundation

/// Plain, read-only views of the data for outside readers (the MCP server).
/// Everything here is computed from the raw events, never stored totals.
public struct Reports {
    public let store: Store
    public let now: Date

    public init(store: Store, now: Date = Date()) {
        self.store = store
        self.now = now
    }

    var settings: AppSettings { store.settings }
    var clock: DayClock { DayClock(dayStartHour: settings.dayStartHour) }

    static func time(_ d: Date?) -> String? { d.map { $0.formatted(Date.ISO8601FormatStyle(timeZone: .current)) } }
    static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    // MARK: Inputs

    /// "2026-10-16", "today", "yesterday" → logical day.
    public func day(_ s: String?) -> Date? {
        let today = clock.dayDate(for: now)
        switch s?.lowercased() {
        case nil, "", "today": return today
        case "yesterday": return clock.addingDays(-1, to: today)
        default: return s.flatMap(clock.date(forKey:))
        }
    }

    /// Tags whose name or path matches `query`, with descendants.
    public func tagFilter(_ query: String?) -> Set<UUID>? {
        guard let q = query?.trimmingCharacters(in: .whitespaces).lowercased(), !q.isEmpty else { return nil }
        let tags = store.tags()
        let hits = tags.filter { $0.name.lowercased() == q || path($0.id, tags).lowercased() == q }
        let matched = hits.isEmpty ? tags.filter { path($0.id, tags).lowercased().contains(q) } : hits
        return GoalMath.expand(matched.map(\.id), tags: tags)
    }

    func path(_ id: UUID?, _ tags: [Tag]) -> String {
        guard id != nil else { return "Untagged" }
        var names: [String] = []
        var current = tags.first { $0.id == id }
        var n = 0
        while let t = current, n < 10 {
            names.insert(t.name, at: 0)
            current = tags.first { $0.id == t.parentID }
            n += 1
        }
        return names.joined(separator: " › ")
    }

    // MARK: Output types

    public struct TagInfo: Codable { public var name: String; public var path: String; public var archived: Bool }

    public struct SessionInfo: Codable {
        public var id: String
        public var start: String?
        public var end: String?
        public var tag: String
        public var mode: String
        public var outcome: String
        public var outcomeReason: String?
        public var workMinutes: Double
        public var pauseMinutes: Double
        public var focus: Int?
        public var energy: Int?
        public var intention: String
        public var intentionDone: Bool?
        public var reflection: String?
        public var interruptions: [String]
        public var source: String
    }

    public struct TagMinutes: Codable { public var tag: String; public var minutes: Double }

    public struct DayInfo: Codable {
        public var date: String
        public var focusMinutes: Double
        public var sessionsCompleted: Int
        public var sessionsTotal: Int
        public var deepBlocks: Int
        public var deepRatio: Double?
        public var focusQuality: Double?
        public var selfInterruptions: Int
        public var externalInterruptions: Int
        public var untrackedMinutes: Double
        public var breakMinutes: Double
        public var byTag: [TagMinutes]
        public var sessions: [SessionInfo]
        public var notes: [String]
        public var tasks: [String]
        public var journal: JournalEntry?
        public var journalNote: String?
    }

    public struct RangeInfo: Codable {
        public var from: String
        public var to: String
        public var focusHours: Double
        public var sessionsCompleted: Int
        public var sessionsTotal: Int
        public var completionRate: Double?
        public var deepBlocks: Int
        public var focusQuality: Double?
        public var selfInterruptions: Int
        public var externalInterruptions: Int
        public var interruptionsPerFocusedHour: Double?
        public var byTag: [TagMinutes]
        public var daily: [DailyInfo]
        public var breakRatio: Double?
        public var breakAdherence: Double?
        public var longestRunWithoutBreakMinutes: Double
        public var medianTransitionDriftMinutes: Double?
        public var planAdherence: Double?
        public var medianStartDelayMinutes: Double?
        public var peakHours: [String]
        public var patterns: [InsightCard]
    }

    public struct DailyInfo: Codable { public var date: String; public var focusMinutes: Double; public var deepBlocks: Int }

    public struct GoalInfo: Codable {
        public var title: String
        public var kind: String
        public var direction: String
        public var status: String
        public var tags: [String]
        public var period: String
        public var periodStart: String?
        public var periodEnd: String?
        public var target: Double
        public var actual: Double
        public var expectedByNow: Double
        public var onPace: Bool
        public var runwayPerDay: Double?
        public var remainingDays: Int
        public var projectedFinish: String?
        public var minimum: Double?
        public var stretch: Double?
        public var ifThenPlan: String
        public var obstacle: String
        public var milestones: [String]
        public var lastPeriods: [String]
    }

    // MARK: Queries

    public func tags() -> [TagInfo] {
        let tags = store.tags()
        return tags.map { TagInfo(name: $0.name, path: path($0.id, tags), archived: $0.archived) }
    }

    public func sessions(from: Date, to: Date, tag: String? = nil) -> [SessionInfo] {
        let interval = DateInterval(start: clock.interval(forDay: from).start, end: clock.interval(forDay: max(from, to)).end)
        let a = store.activity(in: interval)
        let filter = tagFilter(tag)
        let tags = store.tags()
        let segs = Dictionary(grouping: a.segments, by: \.sessionID)
        let ints = Dictionary(grouping: store.interruptions(in: interval), by: { $0.sessionID })
        return a.sessions.filter { s in filter == nil || s.allTagIDs.contains(where: filter!.contains) }.map { s in
            let ss = segs[s.id] ?? []
            return SessionInfo(
                id: s.id.uuidString, start: Self.time(s.start), end: Self.time(s.end),
                tag: s.allTagIDs.isEmpty ? "Untagged" : s.allTagIDs.map { path($0, tags) }.joined(separator: ", "),
                mode: s.mode.rawValue, outcome: s.outcome.rawValue, outcomeReason: s.outcomeReason,
                workMinutes: Self.round1(ss.filter { $0.kind.isWork }.reduce(0) { $0 + $1.duration(now: now) } / 60),
                pauseMinutes: Self.round1(ss.filter { $0.kind == .pause }.reduce(0) { $0 + $1.duration(now: now) } / 60),
                focus: s.focus, energy: s.energy, intention: s.intention, intentionDone: s.intentionDone,
                reflection: s.reflection,
                interruptions: (ints[s.id] ?? []).map { "\($0.kind == .external ? "external" : "self")" + ($0.reason.map { ": \($0)" } ?? "") },
                source: s.source.rawValue)
        }
    }

    public func day(_ date: Date) -> DayInfo {
        let settings = self.settings
        let interval = clock.interval(forDay: date)
        let a = store.activity(in: interval)
        let sum = Metrics.summary(interval: interval, workingWindow: clock.workingWindow(forDay: date, settings: settings),
                                  sessions: a.sessions, segments: a.segments, interruptions: a.interruptions,
                                  settings: settings, now: now)
        let tags = store.tags()
        let key = clock.dayKey(for: interval.start)
        let journal = store.journalEntry(dayKey: key)
        return DayInfo(
            date: key, focusMinutes: Self.round1(sum.focusSeconds / 60), sessionsCompleted: sum.sessionsCompleted,
            sessionsTotal: sum.sessionsTotal, deepBlocks: sum.deepBlocks, deepRatio: sum.deepRatio.map(Self.round1),
            focusQuality: sum.focusQuality.map(Self.round1), selfInterruptions: sum.selfInterruptions,
            externalInterruptions: sum.externalInterruptions, untrackedMinutes: Self.round1(sum.untrackedSeconds / 60),
            breakMinutes: Self.round1(sum.breakSeconds / 60),
            byTag: sum.secondsByTag.map { TagMinutes(tag: path($0.key, tags), minutes: Self.round1($0.value / 60)) }
                .sorted { $0.minutes > $1.minutes },
            sessions: sessions(from: date, to: date),
            notes: store.notes(dayKey: key).map { "\(Self.time($0.at) ?? "") \($0.body)" },
            tasks: store.tasks(dayKey: key).map { ($0.isDone ? "[x] " : "[ ] ") + $0.title },
            journal: settings.shareJournal ? journal : nil,
            journalNote: settings.shareJournal || journal == nil ? nil : "A journal entry exists but journal sharing is off in Ascension's settings.")
    }

    public func range(from: Date, to: Date, tag: String? = nil) -> RangeInfo {
        let settings = self.settings
        let interval = DateInterval(start: clock.interval(forDay: from).start, end: clock.interval(forDay: max(from, to)).end)
        var a = store.activity(in: interval)
        if let filter = tagFilter(tag) {
            a.sessions = a.sessions.filter { $0.allTagIDs.contains(where: filter.contains) }
            let ids = Set(a.sessions.map(\.id))
            a.segments = a.segments.filter { ids.contains($0.sessionID) }
            a.interruptions = a.interruptions.filter { $0.sessionID.map(ids.contains) == true }
        }
        let sum = Metrics.summary(interval: interval, workingWindow: nil, sessions: a.sessions, segments: a.segments,
                                  interruptions: a.interruptions, settings: settings, now: now)
        let tags = store.tags()
        let days = GoalMath.days(in: interval, clock: clock)
        let daily = Insights.dailyStats(days: days, activity: a, settings: settings, clock: clock, now: now)
        let breaks = Insights.breakStats(activity: a, clock: clock, now: now)
        let plans = Insights.planStats(planned: store.plannedBlocks(overlapping: interval), activity: a, tags: tags, now: now)
        let history = store.activity(in: DateInterval(start: now.addingTimeInterval(-120 * 86400), end: now))
        return RangeInfo(
            from: clock.dayKey(for: interval.start), to: clock.dayKey(for: interval.end.addingTimeInterval(-1)),
            focusHours: Self.round1(sum.focusSeconds / 3600), sessionsCompleted: sum.sessionsCompleted,
            sessionsTotal: sum.sessionsTotal, completionRate: sum.completionRate.map(Self.round1), deepBlocks: sum.deepBlocks,
            focusQuality: sum.focusQuality.map(Self.round1), selfInterruptions: sum.selfInterruptions,
            externalInterruptions: sum.externalInterruptions, interruptionsPerFocusedHour: sum.fragmentation.map(Self.round1),
            byTag: sum.secondsByTag.map { TagMinutes(tag: path($0.key, tags), minutes: Self.round1($0.value / 60)) }
                .sorted { $0.minutes > $1.minutes },
            daily: daily.map { DailyInfo(date: clock.dayKey(for: clock.interval(forDay: $0.day).start),
                                         focusMinutes: Self.round1($0.focusSeconds / 60), deepBlocks: $0.deepBlocks) },
            breakRatio: breaks.ratio.map(Self.round1), breakAdherence: breaks.adherence.map(Self.round1),
            longestRunWithoutBreakMinutes: Self.round1(breaks.longestRunWithoutBreakMinutes),
            medianTransitionDriftMinutes: Planning.median(Insights.transitionDrift(activity: a, settings: settings, clock: clock, now: now)).map(Self.round1),
            planAdherence: plans.adherence.map(Self.round1), medianStartDelayMinutes: plans.medianStartDelay.map(Self.round1),
            peakHours: Insights.peakHours(sessions: history.sessions, calendar: clock.calendar).prefix(3).map { Insights.hourLabel($0.hour) },
            patterns: Insights.rules(activity: history, settings: settings, clock: clock, tags: tags,
                                     estimate: store.estimateStats(tagID: nil, now: now), now: now))
    }

    public func goals(includeInactive: Bool = false) -> [GoalInfo] {
        let tags = store.tags()
        return store.goals().filter { includeInactive || $0.status == .active || $0.status == .paused }.map { g in
            let p = store.progress(of: g, now: now)
            let history = store.history(of: g, periods: 4, now: now)
            return GoalInfo(
                title: g.title, kind: g.kind.rawValue, direction: g.direction.rawValue, status: g.status.rawValue,
                tags: g.tagIDs.map { path($0, tags) }, period: g.period.rawValue,
                periodStart: Self.time(p.period.start), periodEnd: Self.time(p.period.end), target: g.target,
                actual: Self.round1(p.actual), expectedByNow: Self.round1(p.expected), onPace: p.onPace,
                runwayPerDay: p.runwayPerDay.map(Self.round1), remainingDays: p.remainingDays,
                projectedFinish: Self.time(p.projectedFinish), minimum: g.minimum, stretch: g.stretch,
                ifThenPlan: g.ifThenPlan, obstacle: g.obstacle,
                milestones: g.milestones.map { ($0.doneAt != nil ? "[x] " : "[ ] ") + $0.title + ($0.due.map { " (due \(Self.time($0) ?? ""))" } ?? "") },
                lastPeriods: history.map { "\(Self.time($0.period.start) ?? ""): \(Self.round1($0.actual)) \($0.met ? "met" : "missed")" })
        }
    }

    public func heatmap(weeks: Int, metric: HeatMetric) -> [String: [Double?]] {
        let settings = self.settings
        let end = clock.interval(forDay: clock.dayDate(for: now)).end
        let range = DateInterval(start: end.addingTimeInterval(-Double(weeks * 7) * 86400), end: end)
        let cells = Insights.heatmap(metric, range: range, activity: store.activity(in: range), clock: clock,
                                     weekStartsOn: settings.weekStartsOn, now: now)
        var cal = clock.calendar
        cal.firstWeekday = settings.weekStartsOn
        var result: [String: [Double?]] = [:]
        for w in 0..<7 {
            let name = cal.weekdaySymbols[(w + settings.weekStartsOn - 1) % 7]
            result[name] = (0..<24).map { h in cells.first { $0.weekday == w && $0.hour == h }?.value.map(Self.round1) }
        }
        return result
    }

    public func journal(from: Date, to: Date) -> [JournalEntry]? {
        guard settings.shareJournal else { return nil }
        return store.journalEntries(fromKey: clock.dayKey(for: clock.interval(forDay: from).start),
                                    toKey: clock.dayKey(for: clock.interval(forDay: to).start))
    }

    public func search(_ query: String) -> [SearchHit] {
        store.search(query, includeJournal: settings.shareJournal)
    }

    public func weeklyReport(containing date: Date) -> [String: String] {
        let r = store.weeklyReport(weekContaining: date, now: now)
        let tags = store.tags()
        func f(_ v: Double) -> String { String(format: "%.1f", v) }
        return [
            "week": "\(clock.dayKey(for: r.week.start)) to \(clock.dayKey(for: r.week.end.addingTimeInterval(-1)))",
            "focusHours": f(r.focusHours) + " (4-week avg \(f(r.avgFocusHours)))",
            "deepBlocks": "\(r.deepBlocks) (4-week avg \(f(r.avgDeepBlocks)))",
            "completionRate": r.completionRate.map { "\(Int($0 * 100))%" } ?? "n/a",
            "hoursByTag": r.hoursByTag.map { "\(path($0.tagID, tags).isEmpty ? "Untagged" : path($0.tagID, tags)): \(f($0.hours))h" }.joined(separator: ", "),
            "bestDay": r.bestDay.map { "\(clock.dayKey(for: clock.interval(forDay: $0.day).start)) \(f($0.hours))h" } ?? "n/a",
            "worstDay": r.worstDay.map { "\(clock.dayKey(for: clock.interval(forDay: $0.day).start)) \(f($0.hours))h" } ?? "n/a",
            "interruptions": "\(r.selfInterruptions) self, \(r.externalInterruptions) external; top reasons: "
                + (r.topInterruptions.isEmpty ? "none logged" : r.topInterruptions.map { "\($0.reason) (\($0.count))" }.joined(separator: ", ")),
            "goals": r.goals.map { "\($0.goal.title): \(f($0.progress.actual))/\(f($0.progress.target)) \($0.progress.onPace ? "on pace" : "behind")" }
                .joined(separator: "; "),
        ]
    }
}
