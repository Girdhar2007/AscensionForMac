import Foundation

/// Tomorrow's first block, planned during the shutdown ritual.
public struct PlannedFirstBlock: Codable, Hashable, Sendable {
    public var tagID: UUID?
    public var intention: String
    /// Minutes after midnight.
    public var startMinutes: Int?

    public init(tagID: UUID? = nil, intention: String = "", startMinutes: Int? = nil) {
        self.tagID = tagID; self.intention = intention; self.startMinutes = startMinutes
    }
}

/// Something you chose to write about on a journal day: a block, tag, goal, to-do, prompt or your own subject.
public struct JournalTopic: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case session, tag, goal, task, prompt, custom }

    public var id: UUID
    public var kind: Kind
    /// The block, tag, goal or to-do it's about.
    public var ref: UUID?
    public var title: String
    public var text: String

    public init(id: UUID = UUID(), kind: Kind, ref: UUID? = nil, title: String, text: String = "") {
        self.id = id; self.kind = kind; self.ref = ref; self.title = title; self.text = text
    }

    /// How it sits in `JournalEntry.tiles`.
    public var tileKey: String { "topic:" + id.uuidString }
}

public struct JournalEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: String { dayKey }
    public var dayKey: String
    public var morningIntention = ""
    /// Anything done that isn't already a session.
    public var done = ""
    public var wins = ""
    public var blockers = ""
    public var energy: Int?
    public var mood: Int?
    public var tomorrowTop3: [String] = ["", "", ""]
    public var firstBlock: PlannedFirstBlock?
    /// The rotating prompt shown for this day and its answer.
    public var prompt: String?
    public var promptAnswer = ""
    public var body = ""
    /// Tiles shown for this day, in order; nil = the default set. Topics appear as "topic:<id>".
    public var tiles: [String]?
    public var topics: [JournalTopic] = []
    public var updatedAt = Date()

    public init(dayKey: String) { self.dayKey = dayKey }

    public var isEmpty: Bool {
        [morningIntention, done, wins, blockers, promptAnswer, body].allSatisfy { $0.isEmpty }
            && topics.allSatisfy(\.text.isEmpty) && energy == nil && mood == nil && tomorrowTop3.allSatisfy(\.isEmpty)
    }

    /// All free text, for search and #tag mentions.
    public var fullText: String {
        ([morningIntention, done, wins, blockers, promptAnswer, body] + tomorrowTop3
            + topics.filter { !$0.text.isEmpty }.map { "\($0.title): \($0.text)" })
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

public struct Attachment: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var dayKey: String
    /// File name inside the Attachments folder (prefixed with the id).
    public var filename: String
    public var addedAt: Date

    public init(id: UUID = UUID(), dayKey: String, filename: String, addedAt: Date = Date()) {
        self.id = id; self.dayKey = dayKey; self.filename = filename; self.addedAt = addedAt
    }

    public var displayName: String { String(filename.dropFirst(37)) }
}

/// Weekly review answers, keyed by the week's first day ("2026-10-12").
public struct Review: Identifiable, Codable, Hashable, Sendable {
    public var id: String { periodKey }
    public var periodKey: String
    public var kind = "weekly"
    public var moved = ""
    public var gotInTheWay = ""
    public var oneChange = ""
    public var updatedAt = Date()

    public init(periodKey: String) { self.periodKey = periodKey }
}

/// "Done" in the journal: finished sessions grouped by top-level tag.
public struct DoneGroup: Identifiable, Sendable {
    public var id: String { tagID?.uuidString ?? "none" }
    public var tagID: UUID?
    public var items: [DoneItem]
    public var seconds: TimeInterval
}

public struct DoneItem: Identifiable, Sendable {
    public var id: UUID { sessionID }
    public var sessionID: UUID
    public var start: Date
    public var title: String
    public var tagID: UUID?
    public var seconds: TimeInterval
    public var intentionDone: Bool?
    public var outcome: SessionOutcome
}

public enum JournalPrompts {
    public static let library = [
        "What's one small win from today, however minor?",
        "What moved forward today that wasn't moving yesterday?",
        "What did you learn today that you'll use again?",
        "What would make tomorrow's first block easy to start?",
        "Who or what helped you today?",
        "What drained your energy today, and can you avoid it tomorrow?",
        "What are you grateful for today?",
        "Where did you procrastinate, and what was the first step you were avoiding?",
        "What did you finish today that future-you will thank you for?",
        "If you repeated today, what one thing would you change?",
    ]

    /// Stable per day, rotating through the library.
    public static func prompt(forDayKey key: String, library: [String] = library) -> String {
        guard !library.isEmpty else { return "" }
        let digits = key.filter(\.isNumber)
        let n = Int(digits) ?? 0
        return library[n % library.count]
    }
}

public enum JournalDraft {
    public static func doneGroups(sessions: [Session], segments: [Segment], tags: [Tag], now: Date) -> [DoneGroup] {
        let work = Dictionary(grouping: segments.filter { $0.kind.isWork }, by: \.sessionID)
            .mapValues { $0.reduce(0) { $0 + $1.duration(now: now) } }
        let items = sessions.filter { $0.outcome != .abandoned && $0.outcome != .running }.map { s in
            DoneItem(sessionID: s.id, start: s.start,
                     title: s.intention.isEmpty ? (s.source == .manual ? "Manual block" : "Focus block") : s.intention,
                     tagID: s.primaryTagID, seconds: work[s.id] ?? 0, intentionDone: s.intentionDone, outcome: s.outcome)
        }
        let grouped = Dictionary(grouping: items) { Metrics.rootTagID($0.tagID, tags: tags) }
        return grouped.map { DoneGroup(tagID: $0.key, items: $0.value.sorted { $0.start < $1.start },
                                       seconds: $0.value.reduce(0) { $0 + $1.seconds }) }
            .sorted { $0.seconds > $1.seconds }
    }

    /// `#study` or `#Slythos` mentions matched against tag names (case- and space-insensitive).
    public static func mentionedTags(in text: String, tags: [Tag]) -> [Tag] {
        let words = text.split(whereSeparator: { $0.isWhitespace || ",.;:!?()".contains($0) })
            .filter { $0.hasPrefix("#") && $0.count > 1 }
            .map { normalise(String($0.dropFirst())) }
        var result: [Tag] = []
        for w in words {
            if let t = tags.first(where: { normalise($0.name) == w }), !result.contains(t) { result.append(t) }
        }
        return result
    }

    static func normalise(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

extension Store {
    // MARK: Journal

    public func journalEntry(dayKey: String) -> JournalEntry? {
        (try? db.query("SELECT * FROM journal_entry WHERE day_key = ?", [.text(dayKey)]))?.first.map(Self.journal)
    }

    public func journalEntries(fromKey: String, toKey: String) -> [JournalEntry] {
        ((try? db.query("SELECT * FROM journal_entry WHERE day_key >= ? AND day_key <= ? ORDER BY day_key",
                        [.text(fromKey), .text(toKey)])) ?? []).map(Self.journal)
    }

    public func allJournalEntries() -> [JournalEntry] {
        ((try? db.query("SELECT * FROM journal_entry ORDER BY day_key")) ?? []).map(Self.journal)
    }

    public func save(_ e: JournalEntry) throws {
        try db.run("""
            INSERT INTO journal_entry(day_key, morning_intention, done, wins, blockers, energy, mood, tomorrow_top3,
              first_block, prompt, prompt_answer, body, updated_at, tiles, topics) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(day_key) DO UPDATE SET morning_intention=excluded.morning_intention, done=excluded.done,
              wins=excluded.wins, blockers=excluded.blockers, energy=excluded.energy, mood=excluded.mood,
              tomorrow_top3=excluded.tomorrow_top3, first_block=excluded.first_block, prompt=excluded.prompt,
              prompt_answer=excluded.prompt_answer, body=excluded.body, updated_at=excluded.updated_at,
              tiles=excluded.tiles, topics=excluded.topics
            """, [.text(e.dayKey), .text(e.morningIntention), .text(e.done), .text(e.wins), .text(e.blockers),
                  SQLValue(e.energy), SQLValue(e.mood), .text(Self.encodeJSON(e.tomorrowTop3)),
                  SQLValue(e.firstBlock.map(Self.encodeJSON)), SQLValue(e.prompt), .text(e.promptAnswer),
                  .text(e.body), SQLValue(e.updatedAt), SQLValue(e.tiles.map(Self.encodeJSON)),
                  SQLValue(e.topics.isEmpty ? nil : Self.encodeJSON(e.topics))])
        try index(kind: "journal", ref: e.dayKey, dayKey: e.dayKey, body: e.fullText)
        changed()
    }

    /// Days (keys) with a non-empty journal entry.
    public func journaledDayKeys(fromKey: String, toKey: String) -> Set<String> {
        Set(journalEntries(fromKey: fromKey, toKey: toKey).filter { !$0.isEmpty }.map(\.dayKey))
    }

    private static func journal(_ r: Row) -> JournalEntry {
        var e = JournalEntry(dayKey: r.string("day_key") ?? "")
        e.morningIntention = r.string("morning_intention") ?? ""
        e.done = r.string("done") ?? ""
        e.wins = r.string("wins") ?? ""
        e.blockers = r.string("blockers") ?? ""
        e.energy = r.int("energy")
        e.mood = r.int("mood")
        e.tomorrowTop3 = decodeJSON([String].self, r.string("tomorrow_top3")) ?? ["", "", ""]
        while e.tomorrowTop3.count < 3 { e.tomorrowTop3.append("") }
        e.firstBlock = decodeJSON(PlannedFirstBlock.self, r.string("first_block"))
        e.prompt = r.string("prompt")
        e.promptAnswer = r.string("prompt_answer") ?? ""
        e.body = r.string("body") ?? ""
        e.tiles = decodeJSON([String].self, r.string("tiles"))
        e.topics = decodeJSON([JournalTopic].self, r.string("topics")) ?? []
        e.updatedAt = r.date("updated_at") ?? Date()
        return e
    }

    // MARK: Attachments

    public static var attachmentsDirectory: URL { defaultDirectory.appendingPathComponent("Attachments", isDirectory: true) }

    /// Copies `file` into the Attachments folder and links it to the day.
    @discardableResult
    public func attach(file: URL, dayKey: String, directory: URL = Store.attachmentsDirectory) throws -> Attachment {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        let att = Attachment(id: id, dayKey: dayKey, filename: id.uuidString + "-" + file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: directory.appendingPathComponent(att.filename))
        try db.run("INSERT INTO attachment(id, day_key, filename, added_at) VALUES(?,?,?,?)",
                   [SQLValue(att.id), .text(dayKey), .text(att.filename), SQLValue(att.addedAt)])
        changed()
        return att
    }

    public func attachments(dayKey: String) -> [Attachment] {
        ((try? db.query("SELECT * FROM attachment WHERE day_key = ? ORDER BY added_at", [.text(dayKey)])) ?? []).compactMap { r in
            guard let id = r.uuid("id") else { return nil }
            return Attachment(id: id, dayKey: r.string("day_key") ?? "", filename: r.string("filename") ?? "",
                              addedAt: r.date("added_at") ?? Date())
        }
    }

    public func deleteAttachment(_ a: Attachment, directory: URL = Store.attachmentsDirectory) throws {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(a.filename))
        try db.run("DELETE FROM attachment WHERE id = ?", [SQLValue(a.id)])
        changed()
    }

    // MARK: Reviews

    public func review(periodKey: String) -> Review? {
        (try? db.query("SELECT * FROM review WHERE period_key = ?", [.text(periodKey)]))?.first.map { r in
            var v = Review(periodKey: periodKey)
            v.kind = r.string("kind") ?? "weekly"
            v.moved = r.string("moved") ?? ""
            v.gotInTheWay = r.string("got_in_way") ?? ""
            v.oneChange = r.string("one_change") ?? ""
            v.updatedAt = r.date("updated_at") ?? Date()
            return v
        }
    }

    public func allReviews() -> [Review] {
        ((try? db.query("SELECT period_key FROM review ORDER BY period_key")) ?? [])
            .compactMap { $0.string("period_key") }.compactMap(review(periodKey:))
    }

    public func save(_ v: Review) throws {
        try db.run("""
            INSERT INTO review(period_key, kind, moved, got_in_way, one_change, updated_at) VALUES(?,?,?,?,?,?)
            ON CONFLICT(period_key) DO UPDATE SET kind=excluded.kind, moved=excluded.moved,
              got_in_way=excluded.got_in_way, one_change=excluded.one_change, updated_at=excluded.updated_at
            """, [.text(v.periodKey), .text(v.kind), .text(v.moved), .text(v.gotInTheWay), .text(v.oneChange),
                  SQLValue(v.updatedAt)])
        try index(kind: "review", ref: v.periodKey, dayKey: v.periodKey,
                  body: [v.moved, v.gotInTheWay, v.oneChange].joined(separator: "\n"))
        changed()
    }
}
