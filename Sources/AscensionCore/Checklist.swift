import Foundation

/// One line of a checklist, in tree order.
public struct ChecklistRow: Identifiable, Hashable, Sendable {
    public var id: UUID { task.id }
    public var task: TaskItem
    public var depth: Int
    public var childCount: Int
    public var doneChildren: Int
}

/// A to-do list with sub-items. Sub-items always share their parent's day.
extension Store {
    /// The day's items (nil = backlog), parents followed by their sub-items.
    public func checklist(dayKey: String?) -> [ChecklistRow] {
        tree(tasks(dayKey: dayKey))
    }

    /// Items linked to a goal, any day; unfinished first.
    public func checklist(goalID: UUID) -> [ChecklistRow] {
        let rows = ((try? db.query("SELECT * FROM task WHERE goal_id = ?", [SQLValue(goalID)])) ?? []).compactMap(Self.taskRow)
        let ids = Set(rows.map(\.id))
        // Include sub-items of linked items too.
        let children = allTasks().filter { $0.parentID.map(ids.contains) == true && !ids.contains($0.id) }
        return tree(rows + children).sorted { a, b in
            let ra = root(of: a.task, in: rows + children), rb = root(of: b.task, in: rows + children)
            if ra.isDone != rb.isDone { return !ra.isDone }
            return false
        }
    }

    /// Unfinished top-level items from days before `dayKey`.
    public func carriedOver(before dayKey: String) -> [TaskItem] {
        ((try? db.query("SELECT * FROM task WHERE day_key < ? AND done_at IS NULL AND parent_id IS NULL ORDER BY day_key, sort_order",
                        [.text(dayKey)])) ?? []).compactMap(Self.taskRow)
    }

    /// Adds an item at the end of its list, or right after `after`.
    @discardableResult
    public func addTask(_ title: String, dayKey: String?, parentID: UUID? = nil, after: UUID? = nil,
                        goalID: UUID? = nil, tagID: UUID? = nil) throws -> TaskItem {
        let parent = parentID.flatMap(task)
        var t = TaskItem(title: title, tagID: tagID ?? parent?.tagID, dayKey: parent?.dayKey ?? dayKey,
                         parentID: parentID, goalID: goalID ?? parent?.goalID)
        var sibs = siblings(parentID: parentID, dayKey: t.dayKey)
        let index = after.flatMap { a in sibs.firstIndex { $0.id == a } }.map { $0 + 1 } ?? sibs.count
        sibs.insert(t, at: index)
        try db.transaction {
            for (i, var s) in sibs.enumerated() {
                s.sortOrder = i
                if s.id == t.id { t = s }
                try save(s)
            }
        }
        return t
    }

    /// Makes an item a sub-item of the one above it. Returns false if there's nothing above at its level.
    @discardableResult
    public func indentTask(_ id: UUID) throws -> Bool {
        guard var t = task(id) else { return false }
        let sibs = siblings(parentID: t.parentID, dayKey: t.dayKey)
        guard let i = sibs.firstIndex(where: { $0.id == id }), i > 0 else { return false }
        let newParent = sibs[i - 1]
        t.parentID = newParent.id
        t.dayKey = newParent.dayKey
        t.sortOrder = (siblings(parentID: newParent.id, dayKey: newParent.dayKey).map(\.sortOrder).max() ?? -1) + 1
        try save(t)
        return true
    }

    /// Moves a sub-item out to its parent's level, just after the parent.
    @discardableResult
    public func outdentTask(_ id: UUID) throws -> Bool {
        guard var t = task(id), let parent = t.parentID.flatMap(task) else { return false }
        var sibs = siblings(parentID: parent.parentID, dayKey: parent.dayKey)
        t.parentID = parent.parentID
        let at = (sibs.firstIndex { $0.id == parent.id } ?? sibs.count - 1) + 1
        sibs.insert(t, at: min(at, sibs.count))
        try db.transaction {
            for (i, var s) in sibs.enumerated() { s.sortOrder = i; try save(s) }
        }
        return true
    }

    /// Drag and drop: puts an item just before `target`, at the target's level.
    public func moveTask(_ id: UUID, before targetID: UUID) throws {
        guard id != targetID, var t = task(id), let target = task(targetID) else { return }
        // Can't move an item inside its own sub-items.
        var cursor = target.parentID
        while let c = cursor { if c == id { return }; cursor = task(c)?.parentID }
        t.parentID = target.parentID
        t.dayKey = target.dayKey
        var sibs = siblings(parentID: target.parentID, dayKey: target.dayKey).filter { $0.id != id }
        sibs.insert(t, at: sibs.firstIndex { $0.id == targetID } ?? sibs.count)
        try db.transaction {
            for (i, var s) in sibs.enumerated() { s.sortOrder = i; try save(s) }
            try moveDescendants(of: id, toDay: target.dayKey)
        }
    }

    /// Ticks an item; ticking a parent ticks its sub-items too.
    public func setDone(_ id: UUID, _ done: Bool, at date: Date = Date()) throws {
        guard var t = task(id) else { return }
        t.doneAt = done ? date : nil
        try db.transaction {
            try save(t)
            if done {
                for var c in descendants(of: id) where c.doneAt == nil {
                    c.doneAt = date
                    try save(c)
                }
            }
        }
    }

    /// Moves items (with their sub-items) to another day; nil = backlog.
    public func moveTasks(_ ids: [UUID], toDay dayKey: String?) throws {
        try db.transaction {
            var order = siblings(parentID: nil, dayKey: dayKey).count
            for id in ids {
                guard var t = task(id) else { continue }
                t.dayKey = dayKey
                t.parentID = nil
                t.sortOrder = order
                order += 1
                try save(t)
                try moveDescendants(of: id, toDay: dayKey)
            }
        }
    }

    // MARK: Helpers

    func siblings(parentID: UUID?, dayKey: String?) -> [TaskItem] {
        let rows: [Row]
        if let parentID {
            rows = (try? db.query("SELECT * FROM task WHERE parent_id = ? ORDER BY sort_order, created_at", [SQLValue(parentID)])) ?? []
        } else if let dayKey {
            rows = (try? db.query("SELECT * FROM task WHERE parent_id IS NULL AND day_key = ? ORDER BY sort_order, created_at",
                                  [.text(dayKey)])) ?? []
        } else {
            rows = (try? db.query("SELECT * FROM task WHERE parent_id IS NULL AND day_key IS NULL ORDER BY sort_order, created_at")) ?? []
        }
        return rows.compactMap(Self.taskRow)
    }

    func descendants(of id: UUID) -> [TaskItem] {
        var result: [TaskItem] = []
        var frontier = [id]
        while let next = frontier.popLast() {
            let kids = siblings(parentID: next, dayKey: nil)
            result += kids
            frontier += kids.map(\.id)
        }
        return result
    }

    private func moveDescendants(of id: UUID, toDay dayKey: String?) throws {
        for var c in descendants(of: id) where c.dayKey != dayKey {
            c.dayKey = dayKey
            try save(c)
        }
    }

    private func root(of t: TaskItem, in all: [TaskItem]) -> TaskItem {
        var current = t
        while let p = current.parentID, let parent = all.first(where: { $0.id == p }) { current = parent }
        return current
    }

    /// Tree order: each parent followed by its sub-items, depth-first.
    func tree(_ items: [TaskItem]) -> [ChecklistRow] {
        let ids = Set(items.map(\.id))
        let byParent = Dictionary(grouping: items) { t in t.parentID.flatMap { ids.contains($0) ? $0 : nil } }
        var rows: [ChecklistRow] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            let kids = (byParent[parent] ?? []).sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
            for k in kids {
                let all = descendantsIn(byParent, k.id)
                rows.append(ChecklistRow(task: k, depth: depth, childCount: all.count, doneChildren: all.filter(\.isDone).count))
                walk(k.id, depth + 1)
            }
        }
        walk(nil, 0)
        return rows
    }

    private func descendantsIn(_ byParent: [UUID?: [TaskItem]], _ id: UUID) -> [TaskItem] {
        let kids = byParent[id] ?? []
        return kids + kids.flatMap { descendantsIn(byParent, $0.id) }
    }

    static func taskRow(_ r: Row) -> TaskItem? {
        guard let id = r.uuid("id") else { return nil }
        return TaskItem(id: id, title: r.string("title") ?? "", tagID: r.uuid("tag_id"), dayKey: r.string("day_key"),
                        estimatePomodoros: r.int("estimate_pomodoros"), doneAt: r.date("done_at"),
                        sortOrder: r.int("sort_order") ?? 0, createdAt: r.date("created_at") ?? Date(),
                        parentID: r.uuid("parent_id"), goalID: r.uuid("goal_id"))
    }
}
