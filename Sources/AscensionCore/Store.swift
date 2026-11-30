import Foundation
import Observation

/// All persistence goes through here. `revision` bumps on every write so
/// views can re-query.
@Observable
public final class Store {
    @ObservationIgnored public let db: Database
    public private(set) var revision = 0

    public static let schemaVersion = 5

    /// `readOnly` is for outside readers such as the MCP server; it never migrates.
    public init(path: String, readOnly: Bool = false) throws {
        db = try Database(path: path, readOnly: readOnly)
        if readOnly {
            guard db.userVersion >= Self.schemaVersion else {
                throw DatabaseError(description: "The database is from an older version. Open Ascension once to upgrade it.")
            }
        } else {
            try migrate()
        }
    }

    public static func inMemory() throws -> Store { try Store(path: ":memory:") }

    /// ~/Library/Application Support/Ascension, or the folder named by the app's `AscensionDataFolder`
    /// Info.plist key (so a separate copy, like the MVP build, never shares data with this one).
    public static var defaultDirectory: URL {
        let name = (Bundle.main.object(forInfoDictionaryKey: "AscensionDataFolder") as? String)?.nilIfBlank ?? "Ascension"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name, isDirectory: true)
    }

    private func migrate() throws {
        if db.userVersion < 1 {
            try db.execute("""
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS tag (
                id TEXT PRIMARY KEY, name TEXT NOT NULL,
                parent_id TEXT REFERENCES tag(id) ON DELETE SET NULL,
                color TEXT NOT NULL, icon TEXT NOT NULL,
                archived INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS session (
                id TEXT PRIMARY KEY, start REAL NOT NULL, end REAL, tz TEXT NOT NULL,
                mode TEXT NOT NULL, preset TEXT,
                primary_tag_id TEXT REFERENCES tag(id) ON DELETE SET NULL,
                secondary_tag_ids TEXT NOT NULL DEFAULT '[]', intention TEXT NOT NULL DEFAULT '',
                planned_work_sec REAL, outcome TEXT NOT NULL, outcome_reason TEXT,
                focus INTEGER, energy INTEGER, intention_done INTEGER, reflection TEXT,
                source TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS session_start ON session(start);
            CREATE TABLE IF NOT EXISTS segment (
                id TEXT PRIMARY KEY,
                session_id TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE,
                kind TEXT NOT NULL, start REAL NOT NULL, end REAL);
            CREATE INDEX IF NOT EXISTS segment_session ON segment(session_id);
            CREATE INDEX IF NOT EXISTS segment_start ON segment(start);
            CREATE TABLE IF NOT EXISTS interruption (
                id TEXT PRIMARY KEY,
                session_id TEXT REFERENCES session(id) ON DELETE CASCADE,
                at REAL NOT NULL, kind TEXT NOT NULL, reason TEXT);
            CREATE INDEX IF NOT EXISTS interruption_at ON interruption(at);
            CREATE TABLE IF NOT EXISTS note (
                id TEXT PRIMARY KEY, at REAL NOT NULL, body TEXT NOT NULL,
                session_id TEXT REFERENCES session(id) ON DELETE SET NULL,
                day_key TEXT NOT NULL, parked INTEGER NOT NULL DEFAULT 0);
            CREATE INDEX IF NOT EXISTS note_day ON note(day_key);
            """)
            db.userVersion = 1
        }
        if db.userVersion < 2 {
            try db.execute("""
            ALTER TABLE session ADD COLUMN task_id TEXT;
            ALTER TABLE session ADD COLUMN estimate_min REAL;
            ALTER TABLE session ADD COLUMN experiment TEXT;
            CREATE TABLE IF NOT EXISTS journal_entry (
                day_key TEXT PRIMARY KEY, morning_intention TEXT NOT NULL DEFAULT '', done TEXT NOT NULL DEFAULT '',
                wins TEXT NOT NULL DEFAULT '', blockers TEXT NOT NULL DEFAULT '', energy INTEGER, mood INTEGER,
                tomorrow_top3 TEXT NOT NULL DEFAULT '[]', first_block TEXT, prompt TEXT, prompt_answer TEXT NOT NULL DEFAULT '',
                body TEXT NOT NULL DEFAULT '', updated_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS attachment (
                id TEXT PRIMARY KEY, day_key TEXT NOT NULL, filename TEXT NOT NULL, added_at REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS attachment_day ON attachment(day_key);
            CREATE TABLE IF NOT EXISTS review (
                period_key TEXT PRIMARY KEY, kind TEXT NOT NULL, moved TEXT NOT NULL DEFAULT '',
                got_in_way TEXT NOT NULL DEFAULT '', one_change TEXT NOT NULL DEFAULT '', updated_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS goal (
                id TEXT PRIMARY KEY, parent_id TEXT, kind TEXT NOT NULL, direction TEXT NOT NULL, title TEXT NOT NULL,
                tag_ids TEXT NOT NULL DEFAULT '[]', target REAL NOT NULL DEFAULT 0, minimum REAL, stretch REAL,
                period TEXT NOT NULL, start REAL NOT NULL, due REAL, if_then TEXT NOT NULL DEFAULT '',
                obstacle TEXT NOT NULL DEFAULT '', obstacle_plan TEXT NOT NULL DEFAULT '', reminder TEXT,
                status TEXT NOT NULL, paused_ranges TEXT NOT NULL DEFAULT '[]', milestones TEXT NOT NULL DEFAULT '[]',
                sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS goal_check_in (
                id TEXT PRIMARY KEY, goal_id TEXT NOT NULL REFERENCES goal(id) ON DELETE CASCADE,
                at REAL NOT NULL, decision TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', snapshot TEXT);
            CREATE TABLE IF NOT EXISTS task (
                id TEXT PRIMARY KEY, title TEXT NOT NULL, tag_id TEXT REFERENCES tag(id) ON DELETE SET NULL,
                day_key TEXT, estimate_pomodoros INTEGER, done_at REAL, sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS task_day ON task(day_key);
            CREATE TABLE IF NOT EXISTS planned_block (
                id TEXT PRIMARY KEY, day_key TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL,
                tag_id TEXT REFERENCES tag(id) ON DELETE SET NULL, intention TEXT NOT NULL DEFAULT '',
                estimate_min REAL, task_id TEXT, calendar_event_id TEXT);
            CREATE INDEX IF NOT EXISTS planned_day ON planned_block(day_key);
            CREATE TABLE IF NOT EXISTS activity_sample (
                id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, seconds REAL NOT NULL,
                bundle_id TEXT NOT NULL, app_name TEXT NOT NULL, window_title TEXT, url TEXT, session_id TEXT);
            CREATE INDEX IF NOT EXISTS sample_at ON activity_sample(at);
            CREATE TABLE IF NOT EXISTS on_task_rule (
                id TEXT PRIMARY KEY, tag_id TEXT, pattern TEXT NOT NULL, on_task INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS experiment (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, arm_a TEXT NOT NULL, arm_b TEXT NOT NULL,
                start REAL NOT NULL, days_per_arm INTEGER NOT NULL, status TEXT NOT NULL);
            CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5(kind, ref, day_key UNINDEXED, body);
            """)
            db.userVersion = 2
            try rebuildSearchIndex()
        }
        if db.userVersion < 3 {
            // Which journal tiles a day shows, in order (NULL = the default set).
            try db.execute("ALTER TABLE journal_entry ADD COLUMN tiles TEXT;")
            db.userVersion = 3
        }
        if db.userVersion < 4 {
            // Sub-items and goal links for to-dos.
            try db.execute("""
            ALTER TABLE task ADD COLUMN parent_id TEXT REFERENCES task(id) ON DELETE CASCADE;
            ALTER TABLE task ADD COLUMN goal_id TEXT REFERENCES goal(id) ON DELETE SET NULL;
            CREATE INDEX IF NOT EXISTS task_parent ON task(parent_id);
            CREATE INDEX IF NOT EXISTS task_goal ON task(goal_id);
            """)
            db.userVersion = 4
        }
        if db.userVersion < 5 {
            // Topics dragged onto a journal day (blocks, tags, goals, to-dos, prompts, your own).
            try db.execute("ALTER TABLE journal_entry ADD COLUMN topics TEXT;")
            db.userVersion = 5
        }
    }

    /// Called after every write (the app uses it to refresh the desktop widget).
    @ObservationIgnored public var onChange: (() -> Void)?

    func changed() {
        revision += 1
        onChange?()
    }

    /// Everything recorded in `interval`, in one fetch.
    public func activity(in interval: DateInterval) -> Activity {
        Activity(sessions: sessions(overlapping: interval), segments: segments(overlapping: interval),
                 interruptions: interruptions(in: interval))
    }

    // MARK: Key-value

    public func value<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let json = try? db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]).first?.string("value"),
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public func setValue<T: Encodable>(_ value: T?, forKey key: String) {
        if let value, let data = try? JSONEncoder().encode(value), let json = String(data: data, encoding: .utf8) {
            try? db.run("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        [.text(key), .text(json)])
        } else {
            try? db.run("DELETE FROM meta WHERE key = ?", [.text(key)])
        }
    }

    public var settings: AppSettings {
        get { Self.decodeSettings(try? db.query("SELECT value FROM meta WHERE key = 'settings'").first?.string("value")) }
        set { setValue(newValue, forKey: "settings"); changed() }
    }

    // MARK: Tags

    public func tags(includeArchived: Bool = true) -> [Tag] {
        let rows = (try? db.query("SELECT * FROM tag ORDER BY sort_order, name")) ?? []
        return rows.compactMap(Self.tag).filter { includeArchived || !$0.archived }
    }

    public func save(_ tag: Tag) throws {
        try db.run("""
            INSERT INTO tag(id, name, parent_id, color, icon, archived, sort_order) VALUES(?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET name=excluded.name, parent_id=excluded.parent_id, color=excluded.color,
              icon=excluded.icon, archived=excluded.archived, sort_order=excluded.sort_order
            """, [SQLValue(tag.id), .text(tag.name), SQLValue(tag.parentID), .text(tag.colorHex),
                  .text(tag.icon), SQLValue(tag.archived), SQLValue(tag.sortOrder)])
        changed()
    }

    public func deleteTag(_ id: UUID) throws {
        try db.run("DELETE FROM tag WHERE id = ?", [SQLValue(id)])
        changed()
    }

    /// Seeds the main areas the first time the app runs.
    public func seedTagsIfEmpty() throws {
        guard tags().isEmpty else { return }
        let study = Tag(name: "Study", colorHex: TagPalette.colors[0], icon: "book.fill", sortOrder: 0)
        let reading = Tag(name: "Reading", parentID: study.id, colorHex: TagPalette.colors[4], icon: "text.book.closed.fill", sortOrder: 0)
        let work = Tag(name: "Work", colorHex: TagPalette.colors[3], icon: "briefcase.fill", sortOrder: 1)
        let personal = Tag(name: "Personal", colorHex: TagPalette.colors[2], icon: "heart.fill", sortOrder: 2)
        let admin = Tag(name: "Admin", colorHex: TagPalette.colors[6], icon: "tray.full.fill", sortOrder: 3)
        for t in [study, reading, work, personal, admin] { try save(t) }
    }

    private static func tag(_ r: Row) -> Tag? {
        guard let id = r.uuid("id"), let name = r.string("name") else { return nil }
        return Tag(id: id, name: name, parentID: r.uuid("parent_id"), colorHex: r.string("color") ?? TagPalette.colors[0],
                   icon: r.string("icon") ?? "circle.fill", archived: r.bool("archived") ?? false,
                   sortOrder: r.int("sort_order") ?? 0)
    }

    // MARK: Sessions

    public func save(_ s: Session) throws {
        let secondary = String(data: try JSONEncoder().encode(s.secondaryTagIDs), encoding: .utf8) ?? "[]"
        try db.run("""
            INSERT INTO session(id, start, end, tz, mode, preset, primary_tag_id, secondary_tag_ids, intention,
              planned_work_sec, outcome, outcome_reason, focus, energy, intention_done, reflection, source,
              task_id, estimate_min, experiment)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET start=excluded.start, end=excluded.end, tz=excluded.tz, mode=excluded.mode,
              preset=excluded.preset, primary_tag_id=excluded.primary_tag_id, secondary_tag_ids=excluded.secondary_tag_ids,
              intention=excluded.intention, planned_work_sec=excluded.planned_work_sec, outcome=excluded.outcome,
              outcome_reason=excluded.outcome_reason, focus=excluded.focus, energy=excluded.energy,
              intention_done=excluded.intention_done, reflection=excluded.reflection, source=excluded.source,
              task_id=excluded.task_id, estimate_min=excluded.estimate_min, experiment=excluded.experiment
            """, [SQLValue(s.id), SQLValue(s.start), SQLValue(s.end), .text(s.timeZoneID), .text(s.mode.rawValue),
                  SQLValue(s.presetName), SQLValue(s.primaryTagID), .text(secondary), .text(s.intention),
                  SQLValue(s.plannedWorkSeconds), .text(s.outcome.rawValue), SQLValue(s.outcomeReason),
                  SQLValue(s.focus), SQLValue(s.energy), SQLValue(s.intentionDone), SQLValue(s.reflection),
                  .text(s.source.rawValue), SQLValue(s.taskID), SQLValue(s.estimateMinutes), SQLValue(s.experiment)])
        indexSession(s)
        changed()
    }

    public func session(_ id: UUID) -> Session? {
        (try? db.query("SELECT * FROM session WHERE id = ?", [SQLValue(id)]))?.first.flatMap(Self.session)
    }

    /// Sessions overlapping `interval` (running sessions count as ending now).
    public func sessions(overlapping interval: DateInterval) -> [Session] {
        let rows = (try? db.query("""
            SELECT * FROM session
            WHERE start < ? AND (end IS NULL OR end > ? OR id IN (SELECT session_id FROM segment WHERE end IS NULL OR end > ?))
            ORDER BY start
            """, [SQLValue(interval.end), SQLValue(interval.start), SQLValue(interval.start)])) ?? []
        return rows.compactMap(Self.session)
    }

    public func allSessions() -> [Session] {
        ((try? db.query("SELECT * FROM session ORDER BY start")) ?? []).compactMap(Self.session)
    }

    public func recentIntentions(limit: Int = 8) -> [String] {
        let rows = (try? db.query("""
            SELECT intention, MAX(start) AS last FROM session WHERE intention <> ''
            GROUP BY intention ORDER BY last DESC LIMIT ?
            """, [SQLValue(limit)])) ?? []
        return rows.compactMap { $0.string("intention") }
    }

    public func deleteSession(_ id: UUID) throws {
        try db.run("DELETE FROM session WHERE id = ?", [SQLValue(id)])
        unindex(kind: "session", ref: id.uuidString)
        changed()
    }

    private static func session(_ r: Row) -> Session? {
        guard let id = r.uuid("id"), let start = r.date("start") else { return nil }
        let secondary = r.string("secondary_tag_ids").flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? []
        return Session(id: id, start: start, end: r.date("end"), timeZoneID: r.string("tz") ?? TimeZone.current.identifier,
                       mode: TimerMode(rawValue: r.string("mode") ?? "") ?? .custom, presetName: r.string("preset"),
                       primaryTagID: r.uuid("primary_tag_id"), secondaryTagIDs: secondary,
                       intention: r.string("intention") ?? "", plannedWorkSeconds: r.double("planned_work_sec"),
                       outcome: SessionOutcome(rawValue: r.string("outcome") ?? "") ?? .completed,
                       outcomeReason: r.string("outcome_reason"), focus: r.int("focus"), energy: r.int("energy"),
                       intentionDone: r.bool("intention_done"), reflection: r.string("reflection"),
                       source: SessionSource(rawValue: r.string("source") ?? "") ?? .timer,
                       taskID: r.uuid("task_id"), estimateMinutes: r.double("estimate_min"),
                       experiment: r.string("experiment"))
    }

    // MARK: Segments

    public func save(_ seg: Segment) throws {
        try db.run("""
            INSERT INTO segment(id, session_id, kind, start, end) VALUES(?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, start=excluded.start, end=excluded.end
            """, [SQLValue(seg.id), SQLValue(seg.sessionID), .text(seg.kind.rawValue), SQLValue(seg.start), SQLValue(seg.end)])
        changed()
    }

    public func deleteSegment(_ id: UUID) throws {
        try db.run("DELETE FROM segment WHERE id = ?", [SQLValue(id)])
        changed()
    }

    public func segments(session id: UUID) -> [Segment] {
        ((try? db.query("SELECT * FROM segment WHERE session_id = ? ORDER BY start", [SQLValue(id)])) ?? [])
            .compactMap(Self.segment)
    }

    public func segments(overlapping interval: DateInterval) -> [Segment] {
        ((try? db.query("SELECT * FROM segment WHERE start < ? AND (end IS NULL OR end > ?) ORDER BY start",
                        [SQLValue(interval.end), SQLValue(interval.start)])) ?? []).compactMap(Self.segment)
    }

    public func allSegments() -> [Segment] {
        ((try? db.query("SELECT * FROM segment ORDER BY start")) ?? []).compactMap(Self.segment)
    }

    private static func segment(_ r: Row) -> Segment? {
        guard let id = r.uuid("id"), let sid = r.uuid("session_id"), let start = r.date("start"),
              let kind = SegmentKind(rawValue: r.string("kind") ?? "") else { return nil }
        return Segment(id: id, sessionID: sid, kind: kind, start: start, end: r.date("end"))
    }

    // MARK: Interruptions

    public func save(_ i: Interruption) throws {
        try db.run("""
            INSERT INTO interruption(id, session_id, at, kind, reason) VALUES(?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET session_id=excluded.session_id, at=excluded.at, kind=excluded.kind, reason=excluded.reason
            """, [SQLValue(i.id), SQLValue(i.sessionID), SQLValue(i.at), .text(i.kind.rawValue), SQLValue(i.reason)])
        changed()
    }

    public func interruptions(in interval: DateInterval) -> [Interruption] {
        ((try? db.query("SELECT * FROM interruption WHERE at >= ? AND at < ? ORDER BY at",
                        [SQLValue(interval.start), SQLValue(interval.end)])) ?? []).compactMap(Self.interruption)
    }

    public func interruptions(session id: UUID) -> [Interruption] {
        ((try? db.query("SELECT * FROM interruption WHERE session_id = ? ORDER BY at", [SQLValue(id)])) ?? [])
            .compactMap(Self.interruption)
    }

    public func allInterruptions() -> [Interruption] {
        ((try? db.query("SELECT * FROM interruption ORDER BY at")) ?? []).compactMap(Self.interruption)
    }

    private static func interruption(_ r: Row) -> Interruption? {
        guard let id = r.uuid("id"), let at = r.date("at"),
              let kind = InterruptionKind(rawValue: r.string("kind") ?? "") else { return nil }
        return Interruption(id: id, sessionID: r.uuid("session_id"), at: at, kind: kind, reason: r.string("reason"))
    }

    // MARK: Notes

    public func save(_ n: Note) throws {
        try db.run("""
            INSERT INTO note(id, at, body, session_id, day_key, parked) VALUES(?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET at=excluded.at, body=excluded.body, session_id=excluded.session_id,
              day_key=excluded.day_key, parked=excluded.parked
            """, [SQLValue(n.id), SQLValue(n.at), .text(n.body), SQLValue(n.sessionID), .text(n.dayKey), SQLValue(n.parked)])
        try index(kind: "note", ref: n.id.uuidString, dayKey: n.dayKey, body: n.body)
        changed()
    }

    public func deleteNote(_ id: UUID) throws {
        try db.run("DELETE FROM note WHERE id = ?", [SQLValue(id)])
        unindex(kind: "note", ref: id.uuidString)
        changed()
    }

    public func notes(dayKey: String) -> [Note] {
        ((try? db.query("SELECT * FROM note WHERE day_key = ? ORDER BY at", [.text(dayKey)])) ?? []).compactMap(Self.note)
    }

    public func parkedNotes() -> [Note] {
        ((try? db.query("SELECT * FROM note WHERE parked = 1 ORDER BY at")) ?? []).compactMap(Self.note)
    }

    public func allNotes() -> [Note] {
        ((try? db.query("SELECT * FROM note ORDER BY at")) ?? []).compactMap(Self.note)
    }

    private static func note(_ r: Row) -> Note? {
        guard let id = r.uuid("id"), let at = r.date("at") else { return nil }
        return Note(id: id, at: at, body: r.string("body") ?? "", sessionID: r.uuid("session_id"),
                    dayKey: r.string("day_key") ?? "", parked: r.bool("parked") ?? false)
    }

    // MARK: Editing

    /// Creates a manual (backfilled) block: one session with one work segment.
    @discardableResult
    public func addManualBlock(tagID: UUID?, start: Date, end: Date, intention: String = "") throws -> Session {
        let session = Session(start: start, end: end, mode: .manual, primaryTagID: tagID, intention: intention,
                              outcome: .completed, source: .manual)
        try db.transaction {
            try save(session)
            try save(Segment(sessionID: session.id, kind: .work, start: start, end: end))
        }
        return session
    }

    /// Moves a finished session's bounds, trimming or stretching its segments to fit.
    public func retime(_ sessionID: UUID, start: Date, end: Date) throws {
        guard var session = session(sessionID), end > start else { return }
        let segs = segments(session: sessionID)
        try db.transaction {
            // Only segments up to the old session end are "inside" it; a trailing break keeps its own times.
            let oldEnd = session.end ?? end
            let inner = segs.filter { $0.start < oldEnd }
            for var seg in inner {
                let segEnd = seg.end ?? end
                if segEnd <= start || seg.start >= end {
                    try deleteSegment(seg.id)
                    continue
                }
                seg.start = max(seg.start, start)
                seg.end = min(segEnd, end)
                try save(seg)
            }
            let kept = segments(session: sessionID).filter { $0.start < end }
            if let first = kept.first, first.start > start {
                if first.kind.isWork { var f = first; f.start = start; try save(f) }
                else { try save(Segment(sessionID: sessionID, kind: .work, start: start, end: first.start)) }
            }
            if let last = kept.last, let lastEnd = last.end, lastEnd < end {
                if last.kind.isWork { var l = last; l.end = end; try save(l) }
                else { try save(Segment(sessionID: sessionID, kind: .work, start: lastEnd, end: end)) }
            }
            if kept.isEmpty { try save(Segment(sessionID: sessionID, kind: .work, start: start, end: end)) }
            // A trailing break shifts so it still begins when the work ends.
            for var seg in segs where seg.kind == .breakTime && seg.start >= oldEnd {
                let length = seg.end.map { $0.timeIntervalSince(seg.start) }
                seg.start = end
                seg.end = length.map { end.addingTimeInterval($0) }
                try save(seg)
            }
            session.start = start
            session.end = end
            try save(session)
        }
    }

    // MARK: Export & backup

    public func exportBundle() -> ExportBundle {
        let settings = self.settings
        return ExportBundle(exportedAt: Date(), schemaVersion: Self.schemaVersion, settings: settings, tags: tags(),
                            sessions: allSessions(), segments: allSegments(), interruptions: allInterruptions(),
                            notes: allNotes(), goals: goals(), journal: settings.shareJournal ? allJournalEntries() : nil)
    }

    /// Keeps one backup per day for the last `keep` days.
    public func rollingBackup(into directory: URL, now: Date = Date(), keep: Int = 14) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "ascension-\(DayClock().dayKey(for: now)).sqlite"
        let target = directory.appendingPathComponent(name)
        if !fm.fileExists(atPath: target.path) { try? db.backup(to: target.path) }
        let backups = ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix("ascension-") && $0.hasSuffix(".sqlite") }.sorted()
        for old in backups.dropLast(keep) { try? fm.removeItem(at: directory.appendingPathComponent(old)) }
    }
}

public struct Activity: Sendable {
    public var sessions: [Session]
    public var segments: [Segment]
    public var interruptions: [Interruption]
}

public struct ExportBundle: Codable, Sendable {
    public var exportedAt: Date
    public var schemaVersion: Int
    public var settings: AppSettings
    public var tags: [Tag]
    public var sessions: [Session]
    public var segments: [Segment]
    public var interruptions: [Interruption]
    public var notes: [Note]
    public var goals: [Goal]? = nil
    /// Present only when journal sharing is switched on.
    public var journal: [JournalEntry]? = nil

    public func json() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(self)
    }
}

extension Store {
    /// Overlays saved settings on the defaults, so settings saved by older versions keep working.
    static func decodeSettings(_ json: String?) -> AppSettings {
        guard let json, let saved = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let defaultsData = try? JSONEncoder().encode(AppSettings()),
              var merged = try? JSONSerialization.jsonObject(with: defaultsData) as? [String: Any] else { return AppSettings() }
        merged.merge(saved) { _, new in new }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return settings
    }

    static func encodeJSON<T: Encodable>(_ v: T) -> String {
        (try? JSONEncoder().encode(v)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }

    static func decodeJSON<T: Decodable>(_ type: T.Type, _ s: String?) -> T? {
        s.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

/// Basic tag colours (the macOS system palette).
public enum TagPalette {
    public static let colors = ["#007AFF", "#FF9500", "#34C759", "#AF52DE", "#32ADE6", "#FF3B30",
                                "#8E8E93", "#FFCC00", "#FF2D55", "#00C7BE", "#5856D6", "#A2845E"]
}

extension ExportBundle {
    /// One row per session, with work minutes summed from its segments.
    public func sessionsCSV() -> String {
        let iso = ISO8601DateFormatter()
        let tagNames = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name) })
        let work = Dictionary(grouping: segments.filter { $0.kind.isWork }, by: \.sessionID)
            .mapValues { $0.reduce(0) { $0 + $1.duration(now: exportedAt) } }
        func field(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        var lines = ["id,start,end,tag,mode,preset,outcome,work_minutes,focus,energy,intention_done,intention,reflection,source"]
        for s in sessions {
            lines.append([
                s.id.uuidString, iso.string(from: s.start), s.end.map(iso.string(from:)) ?? "",
                field(s.primaryTagID.flatMap { tagNames[$0] } ?? ""), s.mode.rawValue, field(s.presetName ?? ""),
                s.outcome.rawValue, String(format: "%.1f", (work[s.id] ?? 0) / 60),
                s.focus.map(String.init) ?? "", s.energy.map(String.init) ?? "",
                s.intentionDone.map { $0 ? "yes" : "no" } ?? "",
                field(s.intention), field(s.reflection ?? ""), s.source.rawValue,
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
