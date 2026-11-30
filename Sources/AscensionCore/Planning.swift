import Foundation

/// A light task. `dayKey` nil = backlog.
public struct TaskItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var tagID: UUID?
    public var dayKey: String?
    public var estimatePomodoros: Int?
    public var doneAt: Date?
    public var sortOrder: Int
    public var createdAt: Date
    /// The item this is a sub-item of.
    public var parentID: UUID?
    /// The goal this to-do counts toward.
    public var goalID: UUID?

    public init(id: UUID = UUID(), title: String, tagID: UUID? = nil, dayKey: String? = nil,
                estimatePomodoros: Int? = nil, doneAt: Date? = nil, sortOrder: Int = 0, createdAt: Date = Date(),
                parentID: UUID? = nil, goalID: UUID? = nil) {
        self.id = id; self.title = title; self.tagID = tagID; self.dayKey = dayKey
        self.estimatePomodoros = estimatePomodoros; self.doneAt = doneAt; self.sortOrder = sortOrder
        self.createdAt = createdAt; self.parentID = parentID; self.goalID = goalID
    }

    public var isDone: Bool { doneAt != nil }
}

/// A block planned ahead (by hand or imported from the calendar).
public struct PlannedBlock: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var dayKey: String
    public var start: Date
    public var end: Date
    public var tagID: UUID?
    public var intention: String
    public var estimateMinutes: Double?
    public var taskID: UUID?
    public var calendarEventID: String?

    public init(id: UUID = UUID(), dayKey: String, start: Date, end: Date, tagID: UUID? = nil, intention: String = "",
                estimateMinutes: Double? = nil, taskID: UUID? = nil, calendarEventID: String? = nil) {
        self.id = id; self.dayKey = dayKey; self.start = start; self.end = end; self.tagID = tagID
        self.intention = intention; self.estimateMinutes = estimateMinutes; self.taskID = taskID
        self.calendarEventID = calendarEventID
    }

    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

/// How long similar work under a tag actually took versus the estimate.
public struct EstimateStats: Sendable {
    public var samples: Int
    /// Median actual ÷ estimated time; above 1 means you underestimate.
    public var medianRatio: Double?
    public var medianActualMinutes: Double?
}

public struct TagSuggestion: Identifiable, Hashable, Sendable {
    public var id: UUID { tagID }
    public var tagID: UUID
    public var reason: String
}

public enum Planning {
    /// Minutes in a Pomodoro, for task estimates.
    public static let pomodoroMinutes = 25.0

    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted()
        return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }

    /// Estimate calibration for a tag (and its children), from sessions with an estimate and finished tasks.
    public static func estimateStats(tagID: UUID?, tags: [Tag], sessions: [Session], segments: [Segment],
                                     tasks: [TaskItem], now: Date) -> EstimateStats {
        let tagSet = tagID.map { GoalMath.expand([$0], tags: tags) }
        let inTag: (UUID?) -> Bool = { id in tagSet == nil || id.map { tagSet!.contains($0) } == true }
        let work = Dictionary(grouping: segments.filter { $0.kind.isWork }, by: \.sessionID)
            .mapValues { $0.reduce(0) { $0 + $1.duration(now: now) } / 60 }
        var ratios: [Double] = [], actuals: [Double] = []
        for s in sessions where s.outcome != .running && inTag(s.primaryTagID) && s.taskID == nil {
            guard let est = s.estimateMinutes, est > 0, let actual = work[s.id], actual > 0 else { continue }
            ratios.append(actual / est)
            actuals.append(actual)
        }
        let byTask = Dictionary(grouping: sessions.filter { $0.taskID != nil }, by: { $0.taskID! })
        for t in tasks where t.isDone && inTag(t.tagID) {
            guard let est = t.estimatePomodoros, est > 0 else { continue }
            let actual = (byTask[t.id] ?? []).reduce(0) { $0 + (work[$1.id] ?? 0) }
            guard actual > 0 else { continue }
            ratios.append(actual / (Double(est) * pomodoroMinutes))
            actuals.append(actual)
        }
        return EstimateStats(samples: ratios.count, medianRatio: median(ratios), medianActualMinutes: median(actuals))
    }

    /// Suggested tags for a new session: calendar event title, front app history, then the usual tag at this hour.
    public static func suggestTags(now: Date, tags: [Tag], recentSessions: [Session], eventTitle: String?,
                                   frontAppTagHistory: [UUID: Int], calendar: Calendar = .current) -> [TagSuggestion] {
        var result: [TagSuggestion] = []
        func add(_ id: UUID, _ reason: String) {
            if !result.contains(where: { $0.tagID == id }), tags.contains(where: { $0.id == id && !$0.archived }) {
                result.append(TagSuggestion(tagID: id, reason: reason))
            }
        }
        if let title = eventTitle?.lowercased(), !title.isEmpty {
            for t in tags.sorted(by: { $0.name.count > $1.name.count }) where title.contains(t.name.lowercased()) {
                add(t.id, "calendar event")
            }
        }
        if let best = frontAppTagHistory.max(by: { $0.value < $1.value }), best.value >= 3 {
            add(best.key, "usual for this app")
        }
        let hour = calendar.component(.hour, from: now), weekday = calendar.component(.weekday, from: now)
        var counts: [UUID: Double] = [:]
        for s in recentSessions {
            guard let tag = s.primaryTagID else { continue }
            let h = calendar.component(.hour, from: s.start)
            guard abs(h - hour) <= 1 else { continue }
            counts[tag, default: 0] += calendar.component(.weekday, from: s.start) == weekday ? 2 : 1
        }
        for (tag, _) in counts.sorted(by: { $0.value > $1.value }).prefix(2) { add(tag, "usual at this hour") }
        return result
    }
}

extension Store {
    // MARK: Tasks

    public func tasks(dayKey: String?) -> [TaskItem] {
        let rows = dayKey.map { (try? db.query("SELECT * FROM task WHERE day_key = ? ORDER BY sort_order, created_at", [.text($0)])) ?? [] }
            ?? ((try? db.query("SELECT * FROM task WHERE day_key IS NULL ORDER BY sort_order, created_at")) ?? [])
        return rows.compactMap(Self.task)
    }

    public func allTasks() -> [TaskItem] {
        ((try? db.query("SELECT * FROM task ORDER BY created_at")) ?? []).compactMap(Self.task)
    }

    public func task(_ id: UUID) -> TaskItem? {
        (try? db.query("SELECT * FROM task WHERE id = ?", [SQLValue(id)]))?.first.flatMap(Self.task)
    }

    /// Today's top 3: unfinished tasks for the day, in order.
    public func topTasks(dayKey: String, limit: Int = 3) -> [TaskItem] {
        Array(checklist(dayKey: dayKey).filter { $0.depth == 0 && !$0.task.isDone }.map(\.task).prefix(limit))
    }

    public func save(_ t: TaskItem) throws {
        try db.run("""
            INSERT INTO task(id, title, tag_id, day_key, estimate_pomodoros, done_at, sort_order, created_at, parent_id, goal_id)
            VALUES(?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET title=excluded.title, tag_id=excluded.tag_id, day_key=excluded.day_key,
              estimate_pomodoros=excluded.estimate_pomodoros, done_at=excluded.done_at, sort_order=excluded.sort_order,
              parent_id=excluded.parent_id, goal_id=excluded.goal_id
            """, [SQLValue(t.id), .text(t.title), SQLValue(t.tagID), SQLValue(t.dayKey), SQLValue(t.estimatePomodoros),
                  SQLValue(t.doneAt), SQLValue(t.sortOrder), SQLValue(t.createdAt), SQLValue(t.parentID), SQLValue(t.goalID)])
        changed()
    }

    public func deleteTask(_ id: UUID) throws {
        try db.run("DELETE FROM task WHERE id = ?", [SQLValue(id)])
        changed()
    }

    /// Focused minutes logged against a task.
    public func minutesSpent(onTask id: UUID, now: Date = Date()) -> Double {
        let rows = (try? db.query("""
            SELECT SUM(COALESCE(g.end, ?) - g.start) AS s FROM segment g JOIN session s ON s.id = g.session_id
            WHERE s.task_id = ? AND g.kind IN ('work', 'overtime')
            """, [SQLValue(now), SQLValue(id)])) ?? []
        return (rows.first?.double("s") ?? 0) / 60
    }

    private static func task(_ r: Row) -> TaskItem? {
        guard let id = r.uuid("id") else { return nil }
        return TaskItem(id: id, title: r.string("title") ?? "", tagID: r.uuid("tag_id"), dayKey: r.string("day_key"),
                        estimatePomodoros: r.int("estimate_pomodoros"), doneAt: r.date("done_at"),
                        sortOrder: r.int("sort_order") ?? 0, createdAt: r.date("created_at") ?? Date(),
                        parentID: r.uuid("parent_id"), goalID: r.uuid("goal_id"))
    }

    // MARK: Planned blocks

    public func plannedBlocks(dayKey: String) -> [PlannedBlock] {
        ((try? db.query("SELECT * FROM planned_block WHERE day_key = ? ORDER BY start", [.text(dayKey)])) ?? []).compactMap(Self.planned)
    }

    public func plannedBlocks(overlapping interval: DateInterval) -> [PlannedBlock] {
        ((try? db.query("SELECT * FROM planned_block WHERE start < ? AND end > ? ORDER BY start",
                        [SQLValue(interval.end), SQLValue(interval.start)])) ?? []).compactMap(Self.planned)
    }

    public func allPlannedBlocks() -> [PlannedBlock] {
        ((try? db.query("SELECT * FROM planned_block ORDER BY start")) ?? []).compactMap(Self.planned)
    }

    public func save(_ p: PlannedBlock) throws {
        try db.run("""
            INSERT INTO planned_block(id, day_key, start, end, tag_id, intention, estimate_min, task_id, calendar_event_id)
            VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET day_key=excluded.day_key, start=excluded.start, end=excluded.end,
              tag_id=excluded.tag_id, intention=excluded.intention, estimate_min=excluded.estimate_min,
              task_id=excluded.task_id, calendar_event_id=excluded.calendar_event_id
            """, [SQLValue(p.id), .text(p.dayKey), SQLValue(p.start), SQLValue(p.end), SQLValue(p.tagID), .text(p.intention),
                  SQLValue(p.estimateMinutes), SQLValue(p.taskID), SQLValue(p.calendarEventID)])
        changed()
    }

    public func deletePlannedBlock(_ id: UUID) throws {
        try db.run("DELETE FROM planned_block WHERE id = ?", [SQLValue(id)])
        changed()
    }

    private static func planned(_ r: Row) -> PlannedBlock? {
        guard let id = r.uuid("id"), let start = r.date("start"), let end = r.date("end") else { return nil }
        return PlannedBlock(id: id, dayKey: r.string("day_key") ?? "", start: start, end: end, tagID: r.uuid("tag_id"),
                            intention: r.string("intention") ?? "", estimateMinutes: r.double("estimate_min"),
                            taskID: r.uuid("task_id"), calendarEventID: r.string("calendar_event_id"))
    }

    /// Calibration for an estimate under `tagID`, over the last 180 days.
    public func estimateStats(tagID: UUID?, now: Date = Date()) -> EstimateStats {
        let interval = DateInterval(start: now.addingTimeInterval(-180 * 86400), end: now)
        let a = activity(in: interval)
        return Planning.estimateStats(tagID: tagID, tags: tags(), sessions: a.sessions, segments: a.segments,
                                      tasks: allTasks(), now: now)
    }
}
