import Foundation

/// One observation of the frontmost app (opt-in).
public struct ActivitySample: Codable, Hashable, Sendable {
    public var at: Date
    public var seconds: Double
    public var bundleID: String
    public var appName: String
    public var windowTitle: String?
    public var url: String?
    public var sessionID: UUID?

    public init(at: Date, seconds: Double, bundleID: String, appName: String, windowTitle: String? = nil,
                url: String? = nil, sessionID: UUID? = nil) {
        self.at = at; self.seconds = seconds; self.bundleID = bundleID; self.appName = appName
        self.windowTitle = windowTitle; self.url = url; self.sessionID = sessionID
    }

    /// The site's host, if a URL was captured.
    public var host: String? { url.flatMap { URL(string: $0)?.host() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } }

    /// What the sample is "in": the site for browsers, else the app.
    public var target: String { host ?? appName }
}

/// Marks an app or site as on- or off-task, for one tag or (tagID nil) for every tag.
public struct OnTaskRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var tagID: UUID?
    /// Matched case-insensitively against the bundle ID, app name or site host.
    public var pattern: String
    public var onTask: Bool

    public init(id: UUID = UUID(), tagID: UUID?, pattern: String, onTask: Bool) {
        self.id = id; self.tagID = tagID; self.pattern = pattern; self.onTask = onTask
    }

    func matches(_ s: ActivitySample) -> Bool {
        let p = pattern.lowercased()
        return s.bundleID.lowercased() == p || s.appName.lowercased() == p || (s.host.map { $0 == p || $0.hasSuffix("." + p) } ?? false)
    }
}

public struct PurityReport: Sendable {
    /// On-task share of sampled time, 0…1.
    public var purity: Double?
    public var sampledSeconds: Double
    /// Time per app/site, most first, with its on-task verdict (nil = not marked).
    public var targets: [(target: String, seconds: Double, onTask: Bool?)]
}

public enum FocusPurity {
    /// The first matching rule for the tag (or an ancestor), then global rules.
    public static func verdict(_ s: ActivitySample, tagID: UUID?, rules: [OnTaskRule], tags: [Tag]) -> Bool? {
        var chain: [UUID?] = []
        var current = tagID
        var guardCount = 0
        while let c = current, guardCount < 10 {
            chain.append(c)
            current = tags.first { $0.id == c }?.parentID
            guardCount += 1
        }
        chain.append(nil)
        for t in chain {
            if let rule = rules.first(where: { $0.tagID == t && $0.matches(s) }) { return rule.onTask }
        }
        return nil
    }

    public static func report(samples: [ActivitySample], tagID: UUID?, rules: [OnTaskRule], tags: [Tag]) -> PurityReport {
        var byTarget: [String: (Double, Bool?)] = [:]
        var onTask = 0.0, total = 0.0
        for s in samples {
            let v = verdict(s, tagID: tagID, rules: rules, tags: tags)
            total += s.seconds
            if v == true { onTask += s.seconds }
            byTarget[s.target, default: (0, v)].0 += s.seconds
        }
        let targets = byTarget.map { (target: $0.key, seconds: $0.value.0, onTask: $0.value.1) }.sorted { $0.seconds > $1.seconds }
        return PurityReport(purity: total >= 60 ? onTask / total : nil, sampledSeconds: total, targets: targets)
    }

    /// Changes of front app/site within the samples.
    public static func switches(_ samples: [ActivitySample]) -> Int {
        zip(samples, samples.dropFirst()).filter { $0.target != $1.target }.count
    }
}

extension Store {
    public func insert(_ s: ActivitySample) throws {
        try db.run("""
            INSERT INTO activity_sample(at, seconds, bundle_id, app_name, window_title, url, session_id) VALUES(?,?,?,?,?,?,?)
            """, [SQLValue(s.at), .double(s.seconds), .text(s.bundleID), .text(s.appName), SQLValue(s.windowTitle),
                  SQLValue(s.url), SQLValue(s.sessionID)])
        // Samples arrive every few seconds; they don't bump `revision` so views don't churn.
    }

    public func samples(in interval: DateInterval) -> [ActivitySample] {
        ((try? db.query("SELECT * FROM activity_sample WHERE at >= ? AND at < ? ORDER BY at",
                        [SQLValue(interval.start), SQLValue(interval.end)])) ?? []).map(Self.sample)
    }

    public func samples(session id: UUID) -> [ActivitySample] {
        ((try? db.query("SELECT * FROM activity_sample WHERE session_id = ? ORDER BY at", [SQLValue(id)])) ?? []).map(Self.sample)
    }

    /// How often each tag was running while this app was in front (for tag suggestions).
    public func tagHistory(forBundleID bundleID: String) -> [UUID: Int] {
        let rows = (try? db.query("""
            SELECT s.primary_tag_id AS tag, COUNT(DISTINCT s.id) AS n FROM activity_sample a JOIN session s ON s.id = a.session_id
            WHERE a.bundle_id = ? AND s.primary_tag_id IS NOT NULL GROUP BY s.primary_tag_id
            """, [.text(bundleID)])) ?? []
        var result: [UUID: Int] = [:]
        for r in rows { if let t = r.uuid("tag") { result[t] = r.int("n") ?? 0 } }
        return result
    }

    public func pruneSamples(olderThanDays days: Int, now: Date = Date()) {
        try? db.run("DELETE FROM activity_sample WHERE at < ?", [SQLValue(now.addingTimeInterval(-Double(days) * 86400))])
    }

    public func deleteAllSamples() throws {
        try db.run("DELETE FROM activity_sample")
        changed()
    }

    private static func sample(_ r: Row) -> ActivitySample {
        ActivitySample(at: r.date("at") ?? Date(), seconds: r.double("seconds") ?? 0, bundleID: r.string("bundle_id") ?? "",
                       appName: r.string("app_name") ?? "", windowTitle: r.string("window_title"), url: r.string("url"),
                       sessionID: r.uuid("session_id"))
    }

    // MARK: On-task rules

    public func onTaskRules() -> [OnTaskRule] {
        ((try? db.query("SELECT * FROM on_task_rule")) ?? []).compactMap { r in
            guard let id = r.uuid("id") else { return nil }
            return OnTaskRule(id: id, tagID: r.uuid("tag_id"), pattern: r.string("pattern") ?? "", onTask: r.bool("on_task") ?? true)
        }
    }

    public func save(_ rule: OnTaskRule) throws {
        try db.run("INSERT OR REPLACE INTO on_task_rule(id, tag_id, pattern, on_task) VALUES(?,?,?,?)",
                   [SQLValue(rule.id), SQLValue(rule.tagID), .text(rule.pattern), SQLValue(rule.onTask)])
        changed()
    }

    /// Sets the verdict for a pattern under a tag, replacing any existing rule for that pair.
    public func mark(pattern: String, tagID: UUID?, onTask: Bool?) throws {
        try db.run("DELETE FROM on_task_rule WHERE lower(pattern) = lower(?) AND tag_id IS ?", [.text(pattern), SQLValue(tagID)])
        if let onTask { try save(OnTaskRule(tagID: tagID, pattern: pattern, onTask: onTask)) } else { changed() }
    }

    public func purity(session: Session) -> PurityReport {
        FocusPurity.report(samples: samples(session: session.id), tagID: session.primaryTagID, rules: onTaskRules(), tags: tags())
    }
}
