import Foundation

public enum TagSort: Sendable {
    /// Alphabetical within each level.
    case name
    /// Most focused time in the last 30 days first (a parent counts its children's time).
    case usage
}

extension Store {
    /// Creates a tag at the end of its siblings, with the next palette colour.
    @discardableResult
    public func addTag(name: String, parentID: UUID? = nil) throws -> Tag {
        let all = tags()
        let siblings = all.filter { $0.parentID == parentID }
        let parent = all.first { $0.id == parentID }
        let tag = Tag(name: name.trimmingCharacters(in: .whitespacesAndNewlines), parentID: parentID,
                      colorHex: TagPalette.colors[all.count % TagPalette.colors.count],
                      icon: parent?.icon ?? "circle.fill",
                      sortOrder: (siblings.map(\.sortOrder).max() ?? -1) + 1)
        try save(tag)
        return tag
    }

    /// Moves a tag up (negative) or down (positive) among its siblings.
    public func moveTag(_ id: UUID, by delta: Int) throws {
        guard let tag = tags().first(where: { $0.id == id }) else { return }
        var siblings = tags().filter { $0.parentID == tag.parentID }
        guard let i = siblings.firstIndex(where: { $0.id == id }) else { return }
        let j = min(max(0, i + delta), siblings.count - 1)
        guard i != j else { return }
        siblings.insert(siblings.remove(at: i), at: j)
        try renumber(siblings)
    }

    /// Re-sorts every level of the hierarchy and saves the new order.
    public func sortTags(by sort: TagSort, now: Date = Date()) throws {
        let all = tags()
        var seconds: [UUID: Double] = [:]
        if sort == .usage {
            let a = activity(in: DateInterval(start: now.addingTimeInterval(-30 * 86400), end: now))
            let sessionTag = Dictionary(uniqueKeysWithValues: a.sessions.map { ($0.id, $0.primaryTagID) })
            for seg in a.segments where seg.kind.isWork {
                // Credit the tag and every ancestor, so parents sort by their whole subtree.
                var current = sessionTag[seg.sessionID] ?? nil
                var guardCount = 0
                while let id = current, guardCount < 10 {
                    seconds[id, default: 0] += seg.duration(now: now)
                    current = all.first { $0.id == id }?.parentID
                    guardCount += 1
                }
            }
        }
        try db.transaction {
            for parent in Set(all.map(\.parentID)) {
                let siblings = all.filter { $0.parentID == parent }.sorted { a, b in
                    switch sort {
                    case .name:
                        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                    case .usage:
                        let sa = seconds[a.id] ?? 0, sb = seconds[b.id] ?? 0
                        return sa != sb ? sa > sb : a.sortOrder < b.sortOrder
                    }
                }
                try renumber(siblings)
            }
        }
    }

    /// Nests a tag under `parentID` (nil = top level), at the end of its new siblings.
    /// Refuses to put a tag under itself or one of its own children. Returns false if refused.
    @discardableResult
    public func setParent(_ id: UUID, to parentID: UUID?) throws -> Bool {
        let all = tags()
        guard var tag = all.first(where: { $0.id == id }) else { return false }
        if let parentID, GoalMath.expand([id], tags: all).contains(parentID) { return false }
        guard tag.parentID != parentID else { return true }
        tag.parentID = parentID
        tag.sortOrder = (all.filter { $0.parentID == parentID }.map(\.sortOrder).max() ?? -1) + 1
        try save(tag)
        return true
    }

    private func renumber(_ ordered: [Tag]) throws {
        for (i, var t) in ordered.enumerated() where t.sortOrder != i {
            t.sortOrder = i
            try save(t)
        }
    }
}
