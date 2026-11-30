import Foundation

public struct SearchHit: Identifiable, Hashable, Sendable {
    public var id: String { kind + ":" + ref }
    /// "note", "session", "journal" or "review".
    public var kind: String
    /// The record's id (or day/period key).
    public var ref: String
    public var dayKey: String
    public var snippet: String
}

/// Full-text search over notes, session intentions and reflections, journal entries and reviews (SQLite FTS5).
extension Store {
    func index(kind: String, ref: String, dayKey: String, body: String) throws {
        try db.run("DELETE FROM search_index WHERE kind = ? AND ref = ?", [.text(kind), .text(ref)])
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try db.run("INSERT INTO search_index(kind, ref, day_key, body) VALUES(?,?,?,?)",
                   [.text(kind), .text(ref), .text(dayKey), .text(body)])
    }

    func unindex(kind: String, ref: String) {
        try? db.run("DELETE FROM search_index WHERE kind = ? AND ref = ?", [.text(kind), .text(ref)])
    }

    func indexSession(_ s: Session) {
        let text = [s.intention, s.reflection ?? "", s.outcomeReason ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
        let clock = DayClock(dayStartHour: settings.dayStartHour)
        try? index(kind: "session", ref: s.id.uuidString, dayKey: clock.dayKey(for: s.start), body: text)
    }

    public func rebuildSearchIndex() throws {
        try db.execute("DELETE FROM search_index")
        for n in allNotes() { try index(kind: "note", ref: n.id.uuidString, dayKey: n.dayKey, body: n.body) }
        for s in allSessions() { indexSession(s) }
        for e in allJournalEntries() { try index(kind: "journal", ref: e.dayKey, dayKey: e.dayKey, body: e.fullText) }
        for r in allReviews() {
            try index(kind: "review", ref: r.periodKey, dayKey: r.periodKey,
                      body: [r.moved, r.gotInTheWay, r.oneChange].joined(separator: "\n"))
        }
    }

    /// Words are prefix-matched and all must appear. Journal hits are left out unless `includeJournal`.
    public func search(_ query: String, includeJournal: Bool = true, limit: Int = 60) -> [SearchHit] {
        let terms = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { "\"\($0)\"*" }
        guard !terms.isEmpty else { return [] }
        let rows = (try? db.query("""
            SELECT kind, ref, day_key, snippet(search_index, 3, '«', '»', '…', 12) AS snip
            FROM search_index WHERE search_index MATCH ? ORDER BY rank LIMIT ?
            """, [.text(terms.joined(separator: " ")), .int(Int64(limit))])) ?? []
        return rows.compactMap { r in
            guard let kind = r.string("kind"), let ref = r.string("ref") else { return nil }
            if !includeJournal, kind == "journal" || kind == "review" { return nil }
            return SearchHit(kind: kind, ref: ref, dayKey: r.string("day_key") ?? "", snippet: r.string("snip") ?? "")
        }
    }
}
