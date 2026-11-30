import Foundation

public enum GoalKind: String, Codable, CaseIterable, Sendable {
    /// Hours on one or more tags.
    case time
    /// Completed sessions on the tags.
    case sessions
    /// Days with a journal entry.
    case journal
    /// Days with at least 10 minutes on the tags.
    case habitDays
    /// A checklist of outcomes with due dates.
    case milestone

    public var unit: String {
        switch self {
        case .time: "h"
        case .sessions: "sessions"
        case .journal, .habitDays: "days"
        case .milestone: "done"
        }
    }

    public var label: String {
        switch self {
        case .time: "Time"
        case .sessions: "Sessions"
        case .journal: "Journaling"
        case .habitDays: "Days showing up"
        case .milestone: "Milestones"
        }
    }
}

public enum GoalDirection: String, Codable, CaseIterable, Sendable {
    /// At least the target.
    case floor
    /// At most the target (e.g. under 1 hour of Admin a day).
    case ceiling
}

public enum GoalPeriod: String, Codable, CaseIterable, Sendable {
    case day, week, month
    /// From the goal's start to its due date.
    case range
}

public enum GoalStatus: String, Codable, CaseIterable, Sendable {
    case active, paused, done, dropped
}

public struct Milestone: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var due: Date?
    public var doneAt: Date?

    public init(id: UUID = UUID(), title: String, due: Date? = nil, doneAt: Date? = nil) {
        self.id = id; self.title = title; self.due = due; self.doneAt = doneAt
    }
}

/// If-then cue: remind on these weekdays (1 = Sunday … 7 = Saturday) at `minutes` after midnight.
public struct GoalReminder: Codable, Hashable, Sendable {
    public var weekdays: [Int]
    public var minutes: Int

    public init(weekdays: [Int], minutes: Int) { self.weekdays = weekdays; self.minutes = minutes }
}

public struct PauseRange: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date?

    public init(start: Date, end: Date? = nil) { self.start = start; self.end = end }

    public func contains(_ d: Date) -> Bool { d >= start && (end.map { d < $0 } ?? true) }
}

public struct Goal: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// For goal trees: a long-term goal broken into milestones and weekly targets.
    public var parentID: UUID?
    public var kind: GoalKind
    public var direction: GoalDirection
    public var title: String
    public var tagIDs: [UUID]
    /// Per period, in the kind's unit (hours for time goals).
    public var target: Double
    /// A reachable floor for a bad week.
    public var minimum: Double?
    public var stretch: Double?
    public var period: GoalPeriod
    public var start: Date
    public var due: Date?
    public var ifThenPlan: String
    public var obstacle: String
    public var obstaclePlan: String
    public var reminder: GoalReminder?
    public var status: GoalStatus
    public var pausedRanges: [PauseRange]
    public var milestones: [Milestone]
    public var sortOrder: Int
    public var createdAt: Date

    public init(id: UUID = UUID(), parentID: UUID? = nil, kind: GoalKind = .time, direction: GoalDirection = .floor,
                title: String, tagIDs: [UUID] = [], target: Double = 10, minimum: Double? = nil, stretch: Double? = nil,
                period: GoalPeriod = .week, start: Date = Date(), due: Date? = nil, ifThenPlan: String = "",
                obstacle: String = "", obstaclePlan: String = "", reminder: GoalReminder? = nil,
                status: GoalStatus = .active, pausedRanges: [PauseRange] = [], milestones: [Milestone] = [],
                sortOrder: Int = 0, createdAt: Date = Date()) {
        self.id = id; self.parentID = parentID; self.kind = kind; self.direction = direction; self.title = title
        self.tagIDs = tagIDs; self.target = target; self.minimum = minimum; self.stretch = stretch
        self.period = period; self.start = start; self.due = due; self.ifThenPlan = ifThenPlan
        self.obstacle = obstacle; self.obstaclePlan = obstaclePlan; self.reminder = reminder; self.status = status
        self.pausedRanges = pausedRanges; self.milestones = milestones; self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    public func isPaused(on date: Date) -> Bool { pausedRanges.contains { $0.contains(date) } }
}

public enum CheckInDecision: String, Codable, CaseIterable, Sendable { case keep, adjust, drop }

public struct GoalCheckIn: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var goalID: UUID
    public var at: Date
    public var decision: CheckInDecision
    public var note: String
    /// The goal as it was before the change, as JSON.
    public var snapshot: String?

    public init(id: UUID = UUID(), goalID: UUID, at: Date = Date(), decision: CheckInDecision, note: String = "",
                snapshot: String? = nil) {
        self.id = id; self.goalID = goalID; self.at = at; self.decision = decision; self.note = note
        self.snapshot = snapshot
    }
}

public struct PacePoint: Identifiable, Sendable {
    public var id: Date { day }
    public var day: Date
    /// nil for days still ahead.
    public var actual: Double?
    public var expected: Double
}

public struct GoalProgress: Sendable {
    public var period: DateInterval
    public var actual: Double
    public var expected: Double
    public var target: Double
    public var onPace: Bool
    /// Ceiling goals: at 80% or more of the cap.
    public var nearCap = false
    public var reachedMinimum = false
    public var reachedTarget = false
    public var reachedStretch = false
    /// Units per remaining active day needed to hit the target (floor goals).
    public var runwayPerDay: Double?
    public var remainingDays = 0
    public var projected: Double?
    /// When the target is (or will be, at this rate) reached; nil if not within the period.
    public var projectedFinish: Date?
    public var series: [PacePoint] = []
    public var milestonesDone = 0
    public var milestonesTotal = 0
    public var overdueMilestones = 0
    public var nextMilestone: Milestone?

    public var fraction: Double { target > 0 ? min(1, actual / target) : 0 }
}

/// One past period's result, for consistency and history.
public struct PeriodResult: Identifiable, Sendable {
    public var id: Date { period.start }
    public var period: DateInterval
    public var actual: Double
    public var met: Bool
}

public enum GoalMath {
    /// Tag IDs plus all their descendants.
    public static func expand(_ ids: [UUID], tags: [Tag]) -> Set<UUID> {
        var result = Set(ids)
        var frontier = ids
        while let next = frontier.popLast() {
            for t in tags where t.parentID == next && result.insert(t.id).inserted { frontier.append(t.id) }
        }
        return result
    }

    /// The period containing `date` (logical days, so 1am counts toward yesterday).
    public static func periodInterval(_ goal: Goal, containing date: Date, clock: DayClock, weekStartsOn: Int) -> DateInterval {
        var cal = clock.calendar
        cal.firstWeekday = weekStartsOn
        let day = clock.dayDate(for: date)
        func span(_ firstDay: Date, _ lastDayExclusive: Date) -> DateInterval {
            DateInterval(start: clock.interval(forDay: firstDay).start, end: clock.interval(forDay: lastDayExclusive).start)
        }
        switch goal.period {
        case .day:
            return clock.interval(forDay: day)
        case .week:
            let start = cal.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            return span(start, clock.addingDays(7, to: start))
        case .month:
            let i = cal.dateInterval(of: .month, for: day) ?? DateInterval(start: day, duration: 86400 * 30)
            return span(i.start, cal.startOfDay(for: i.end))
        case .range:
            let first = clock.dayDate(for: goal.start)
            let last = goal.due.map { clock.dayDate(for: $0) } ?? day
            return span(first, clock.addingDays(1, to: max(first, last)))
        }
    }

    /// The days (midnights) of `interval`.
    static func days(in interval: DateInterval, clock: DayClock) -> [Date] {
        var result: [Date] = []
        var d = clock.dayDate(for: interval.start)
        while clock.interval(forDay: d).start < interval.end {
            result.append(d)
            d = clock.addingDays(1, to: d)
        }
        return result
    }

    /// Per-day values of the goal's measure.
    static func dailyValues(_ goal: Goal, days: [Date], clock: DayClock, tags: [Tag], activity: Activity,
                            journaled: Set<String>, now: Date) -> [Date: Double] {
        let tagSet = expand(goal.tagIDs, tags: tags)
        let matches: (Session) -> Bool = { s in
            goal.tagIDs.isEmpty || s.primaryTagID.map(tagSet.contains) == true
                || s.secondaryTagIDs.contains(where: tagSet.contains)
        }
        let sessionByID = Dictionary(uniqueKeysWithValues: activity.sessions.map { ($0.id, $0) })
        var values: [Date: Double] = [:]
        for day in days {
            let di = clock.interval(forDay: day)
            switch goal.kind {
            case .time, .habitDays:
                var seconds = 0.0
                for seg in activity.segments where seg.kind.isWork {
                    guard let s = sessionByID[seg.sessionID], matches(s), let c = Metrics.clip(seg, to: di, now: now) else { continue }
                    seconds += c.end.timeIntervalSince(c.start)
                }
                values[day] = goal.kind == .time ? seconds / 3600 : (seconds >= 600 ? 1 : 0)
            case .sessions:
                values[day] = Double(activity.sessions.filter {
                    $0.outcome == .completed && di.contains($0.start) && matches($0)
                }.count)
            case .journal:
                values[day] = journaled.contains(clock.dayKey(for: di.start)) ? 1 : 0
            case .milestone:
                values[day] = 0
            }
        }
        return values
    }

    public static func progress(_ goal: Goal, now: Date, clock: DayClock, settings: AppSettings, tags: [Tag],
                                activity: Activity, journaled: Set<String>) -> GoalProgress {
        let period = periodInterval(goal, containing: now, clock: clock, weekStartsOn: settings.weekStartsOn)
        if goal.kind == .milestone { return milestoneProgress(goal, period: period, now: now) }

        let days = days(in: period, clock: clock)
        let values = dailyValues(goal, days: days, clock: clock, tags: tags, activity: activity, journaled: journaled, now: now)
        let today = clock.dayDate(for: now)
        // Rest days and paused days don't count toward pace.
        func isActive(_ day: Date) -> Bool {
            !settings.restDays.contains(clock.calendar.component(.weekday, from: day))
                && !goal.isPaused(on: clock.interval(forDay: day).start.addingTimeInterval(3600))
        }
        let active = days.filter(isActive)
        let activeCount = Double(max(1, active.count))
        // Share of today gone, measured through the working window.
        let window = clock.workingWindow(forDay: today, settings: settings)
        let todayFraction = min(1, max(0, now.timeIntervalSince(window.start) / window.duration))
        let elapsedActive = active.reduce(0.0) { sum, d in
            d < today ? sum + 1 : d == today ? sum + todayFraction : sum
        }
        let fraction = goal.period == .day ? (goal.direction == .ceiling ? 1 : todayFraction) : elapsedActive / activeCount
        let actual = days.filter { $0 <= today }.reduce(0.0) { $0 + (values[$1] ?? 0) }
        let target = goal.target
        let expected = target * fraction

        var p = GoalProgress(period: period, actual: actual, expected: expected, target: target, onPace: true)
        p.reachedTarget = actual >= target
        p.reachedMinimum = goal.minimum.map { actual >= $0 } ?? p.reachedTarget
        p.reachedStretch = goal.stretch.map { actual >= $0 } ?? false
        if goal.direction == .ceiling {
            p.onPace = actual <= target
            p.nearCap = actual >= target * 0.8
        } else {
            p.onPace = actual + target * 0.005 >= expected
            let remaining = active.filter { $0 > today || ($0 == today && todayFraction < 1) }
            p.remainingDays = remaining.count
            if !p.reachedTarget, !remaining.isEmpty {
                p.runwayPerDay = (target - actual) / Double(remaining.count)
            }
            if fraction > 0.05 { p.projected = actual / fraction }
        }

        // Cumulative series and the day the target was or will be reached.
        var cumulative = 0.0, cumulativeExpected = 0.0
        for d in days {
            if isActive(d) { cumulativeExpected += target / activeCount }
            var actualValue: Double?
            if d <= today {
                cumulative += values[d] ?? 0
                actualValue = cumulative
                if goal.direction == .floor, p.projectedFinish == nil, cumulative >= target, target > 0 {
                    p.projectedFinish = d
                }
            }
            p.series.append(PacePoint(day: d, actual: actualValue, expected: cumulativeExpected))
        }
        if goal.direction == .floor, p.projectedFinish == nil, actual > 0, elapsedActive > 0 {
            let rate = actual / elapsedActive
            var needed = (target - actual) / rate
            for d in active where d >= today {
                let available = d == today ? 1 - todayFraction : 1
                if needed <= available { p.projectedFinish = d; break }
                needed -= available
            }
        }
        return p
    }

    static func milestoneProgress(_ goal: Goal, period: DateInterval, now: Date) -> GoalProgress {
        let total = goal.milestones.count
        let done = goal.milestones.filter { $0.doneAt != nil }.count
        let overdue = goal.milestones.filter { $0.doneAt == nil && ($0.due.map { $0 < now } ?? false) }.count
        let dueByNow = goal.milestones.filter { $0.due.map { $0 <= now } ?? false }.count
        var p = GoalProgress(period: period, actual: Double(done), expected: Double(dueByNow), target: Double(total),
                             onPace: overdue == 0)
        p.milestonesDone = done
        p.milestonesTotal = total
        p.overdueMilestones = overdue
        p.reachedTarget = total > 0 && done == total
        p.reachedMinimum = p.reachedTarget
        p.nextMilestone = goal.milestones.filter { $0.doneAt == nil }
            .min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        if p.reachedTarget { p.projectedFinish = goal.milestones.compactMap(\.doneAt).max() }
        return p
    }

    /// The last `count` complete periods before the current one (day/week/month goals).
    public static func history(_ goal: Goal, count: Int, now: Date, clock: DayClock, settings: AppSettings, tags: [Tag],
                               activity: Activity, journaled: Set<String>) -> [PeriodResult] {
        guard goal.period != .range, goal.kind != .milestone else { return [] }
        var results: [PeriodResult] = []
        var cursor = periodInterval(goal, containing: now, clock: clock, weekStartsOn: settings.weekStartsOn).start
        for _ in 0..<count {
            let prev = periodInterval(goal, containing: cursor.addingTimeInterval(-3600), clock: clock,
                                      weekStartsOn: settings.weekStartsOn)
            let days = days(in: prev, clock: clock)
            let values = dailyValues(goal, days: days, clock: clock, tags: tags, activity: activity, journaled: journaled, now: now)
            let actual = values.values.reduce(0, +)
            let threshold = goal.minimum ?? goal.target
            let met = goal.direction == .ceiling ? actual <= goal.target : actual >= threshold
            let paused = days.allSatisfy { goal.isPaused(on: clock.interval(forDay: $0).start.addingTimeInterval(3600)) }
            if !paused { results.append(PeriodResult(period: prev, actual: actual, met: met)) }
            cursor = prev.start
        }
        return results.reversed()
    }
}

extension Store {
    public func goals() -> [Goal] {
        ((try? db.query("SELECT * FROM goal ORDER BY sort_order, created_at")) ?? []).compactMap(Self.goal)
    }

    public func goal(_ id: UUID) -> Goal? {
        (try? db.query("SELECT * FROM goal WHERE id = ?", [SQLValue(id)]))?.first.flatMap(Self.goal)
    }

    public func save(_ g: Goal) throws {
        try db.run("""
            INSERT INTO goal(id, parent_id, kind, direction, title, tag_ids, target, minimum, stretch, period, start, due,
              if_then, obstacle, obstacle_plan, reminder, status, paused_ranges, milestones, sort_order, created_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET parent_id=excluded.parent_id, kind=excluded.kind, direction=excluded.direction,
              title=excluded.title, tag_ids=excluded.tag_ids, target=excluded.target, minimum=excluded.minimum,
              stretch=excluded.stretch, period=excluded.period, start=excluded.start, due=excluded.due,
              if_then=excluded.if_then, obstacle=excluded.obstacle, obstacle_plan=excluded.obstacle_plan,
              reminder=excluded.reminder, status=excluded.status, paused_ranges=excluded.paused_ranges,
              milestones=excluded.milestones, sort_order=excluded.sort_order
            """, [SQLValue(g.id), SQLValue(g.parentID), .text(g.kind.rawValue), .text(g.direction.rawValue), .text(g.title),
                  .text(Self.encodeJSON(g.tagIDs)), .double(g.target), SQLValue(g.minimum), SQLValue(g.stretch),
                  .text(g.period.rawValue), SQLValue(g.start), SQLValue(g.due), .text(g.ifThenPlan), .text(g.obstacle),
                  .text(g.obstaclePlan), SQLValue(g.reminder.map(Self.encodeJSON)), .text(g.status.rawValue),
                  .text(Self.encodeJSON(g.pausedRanges)), .text(Self.encodeJSON(g.milestones)), SQLValue(g.sortOrder),
                  SQLValue(g.createdAt)])
        changed()
    }

    public func deleteGoal(_ id: UUID) throws {
        try db.run("UPDATE goal SET parent_id = NULL WHERE parent_id = ?", [SQLValue(id)])
        try db.run("DELETE FROM goal WHERE id = ?", [SQLValue(id)])
        changed()
    }

    /// Pauses (or resumes) a goal, keeping its history.
    public func setPaused(_ goalID: UUID, _ paused: Bool, at date: Date = Date()) throws {
        guard var g = goal(goalID) else { return }
        if paused, g.status != .paused {
            g.status = .paused
            g.pausedRanges.append(PauseRange(start: date))
        } else if !paused, g.status == .paused {
            g.status = .active
            if let i = g.pausedRanges.lastIndex(where: { $0.end == nil }) { g.pausedRanges[i].end = date }
        }
        try save(g)
    }

    public func checkIns(goal id: UUID) -> [GoalCheckIn] {
        ((try? db.query("SELECT * FROM goal_check_in WHERE goal_id = ? ORDER BY at", [SQLValue(id)])) ?? []).compactMap { r in
            guard let id = r.uuid("id"), let gid = r.uuid("goal_id"), let at = r.date("at") else { return nil }
            return GoalCheckIn(id: id, goalID: gid, at: at,
                               decision: CheckInDecision(rawValue: r.string("decision") ?? "") ?? .keep,
                               note: r.string("note") ?? "", snapshot: r.string("snapshot"))
        }
    }

    public func save(_ c: GoalCheckIn) throws {
        try db.run("INSERT OR REPLACE INTO goal_check_in(id, goal_id, at, decision, note, snapshot) VALUES(?,?,?,?,?,?)",
                   [SQLValue(c.id), SQLValue(c.goalID), SQLValue(c.at), .text(c.decision.rawValue), .text(c.note),
                    SQLValue(c.snapshot)])
        changed()
    }

    /// Records a weekly check-in decision; `drop` also marks the goal dropped.
    public func checkIn(_ goalID: UUID, decision: CheckInDecision, note: String, at: Date = Date()) throws {
        guard var g = goal(goalID) else { return }
        try save(GoalCheckIn(goalID: goalID, at: at, decision: decision, note: note, snapshot: Self.encodeJSON(g)))
        if decision == .drop {
            g.status = .dropped
            try save(g)
        }
    }

    /// Progress for a goal, fetching what it needs.
    public func progress(of goal: Goal, now: Date = Date()) -> GoalProgress {
        let settings = self.settings
        let clock = DayClock(dayStartHour: settings.dayStartHour)
        let period = GoalMath.periodInterval(goal, containing: now, clock: clock, weekStartsOn: settings.weekStartsOn)
        return GoalMath.progress(goal, now: now, clock: clock, settings: settings, tags: tags(),
                                 activity: activity(in: period), journaled: journaledKeys(in: period, clock: clock))
    }

    public func history(of goal: Goal, periods: Int, now: Date = Date()) -> [PeriodResult] {
        let settings = self.settings
        let clock = DayClock(dayStartHour: settings.dayStartHour)
        let current = GoalMath.periodInterval(goal, containing: now, clock: clock, weekStartsOn: settings.weekStartsOn)
        let span = DateInterval(start: current.start.addingTimeInterval(-current.duration * Double(periods) - 86400 * 31),
                                end: current.start)
        return GoalMath.history(goal, count: periods, now: now, clock: clock, settings: settings, tags: tags(),
                                activity: activity(in: span), journaled: journaledKeys(in: span, clock: clock))
    }

    func journaledKeys(in interval: DateInterval, clock: DayClock) -> Set<String> {
        journaledDayKeys(fromKey: clock.dayKey(for: interval.start), toKey: clock.dayKey(for: interval.end))
    }

    private static func goal(_ r: Row) -> Goal? {
        guard let id = r.uuid("id"), let start = r.date("start") else { return nil }
        return Goal(id: id, parentID: r.uuid("parent_id"), kind: GoalKind(rawValue: r.string("kind") ?? "") ?? .time,
                    direction: GoalDirection(rawValue: r.string("direction") ?? "") ?? .floor,
                    title: r.string("title") ?? "", tagIDs: decodeJSON([UUID].self, r.string("tag_ids")) ?? [],
                    target: r.double("target") ?? 0, minimum: r.double("minimum"), stretch: r.double("stretch"),
                    period: GoalPeriod(rawValue: r.string("period") ?? "") ?? .week, start: start, due: r.date("due"),
                    ifThenPlan: r.string("if_then") ?? "", obstacle: r.string("obstacle") ?? "",
                    obstaclePlan: r.string("obstacle_plan") ?? "",
                    reminder: decodeJSON(GoalReminder.self, r.string("reminder")),
                    status: GoalStatus(rawValue: r.string("status") ?? "") ?? .active,
                    pausedRanges: decodeJSON([PauseRange].self, r.string("paused_ranges")) ?? [],
                    milestones: decodeJSON([Milestone].self, r.string("milestones")) ?? [],
                    sortOrder: r.int("sort_order") ?? 0, createdAt: r.date("created_at") ?? start)
    }
}
