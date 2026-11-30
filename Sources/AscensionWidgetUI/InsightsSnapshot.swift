import Foundation

/// What the desktop widget shows. The app writes it as JSON; the sandboxed widget only reads it.
public struct InsightsSnapshot: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        public var label: String
        public var seconds: Double
        public var isToday: Bool
        public init(label: String, seconds: Double, isToday: Bool) { self.label = label; self.seconds = seconds; self.isToday = isToday }
    }

    public struct Slice: Codable, Equatable, Sendable {
        public var name: String
        public var colorHex: String
        public var seconds: Double
        public init(name: String, colorHex: String, seconds: Double) { self.name = name; self.colorHex = colorHex; self.seconds = seconds }
    }

    public struct GoalLine: Codable, Equatable, Sendable {
        public var title: String
        public var detail: String
        public var fraction: Double
        public var onPace: Bool
        public init(title: String, detail: String, fraction: Double, onPace: Bool) {
            self.title = title; self.detail = detail; self.fraction = fraction; self.onPace = onPace
        }
    }

    /// The block or break running right now.
    public struct Live: Codable, Equatable, Sendable {
        public var label: String
        public var colorHex: String
        public var intention: String
        public var isBreak: Bool
        public var isPaused: Bool
        /// Counting down to this…
        public var endsAt: Date?
        /// …or up from this (Flowtime, overtime).
        public var countsUpFrom: Date?
        /// Shown as-is when paused or waiting.
        public var frozenText: String?
        public init(label: String, colorHex: String, intention: String, isBreak: Bool, isPaused: Bool,
                    endsAt: Date? = nil, countsUpFrom: Date? = nil, frozenText: String? = nil) {
            self.label = label; self.colorHex = colorHex; self.intention = intention; self.isBreak = isBreak
            self.isPaused = isPaused; self.endsAt = endsAt; self.countsUpFrom = countsUpFrom; self.frozenText = frozenText
        }
    }

    public var generatedAt: Date
    public var todaySeconds: Double
    /// Mean focus per day over the previous 7 days.
    public var averageSeconds: Double
    public var blocks: Int
    public var deepBlocks: Int
    public var focusQuality: Double?
    public var interruptions: Int
    /// Days in a row with any focus, ending today (or yesterday if today has none yet).
    public var streak: Int
    /// The last 7 days, oldest first.
    public var week: [Day]
    /// Today's time by top-level tag, largest first.
    public var tags: [Slice]
    public var goals: [GoalLine]
    public var insight: String?
    public var live: Live?

    public init(generatedAt: Date, todaySeconds: Double, averageSeconds: Double, blocks: Int, deepBlocks: Int,
                focusQuality: Double?, interruptions: Int, streak: Int, week: [Day], tags: [Slice], goals: [GoalLine],
                insight: String?, live: Live?) {
        self.generatedAt = generatedAt; self.todaySeconds = todaySeconds; self.averageSeconds = averageSeconds
        self.blocks = blocks; self.deepBlocks = deepBlocks; self.focusQuality = focusQuality; self.interruptions = interruptions
        self.streak = streak; self.week = week; self.tags = tags; self.goals = goals; self.insight = insight; self.live = live
    }

    // MARK: File

    /// `~/Library/Application Support/<dataFolder>/Widget`. Uses the real home folder, since a
    /// sandboxed widget's NSHomeDirectory() points inside its container.
    public static func directory(dataFolder: String) -> URL {
        var home = NSHomeDirectory()
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { home = String(cString: dir) }
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/\(dataFolder)/Widget", isDirectory: true)
    }

    public static func fileURL(dataFolder: String) -> URL {
        directory(dataFolder: dataFolder).appendingPathComponent("insights.json")
    }

    public static func load(dataFolder: String) -> InsightsSnapshot? {
        guard let data = try? Data(contentsOf: fileURL(dataFolder: dataFolder)) else { return nil }
        return try? decoder.decode(InsightsSnapshot.self, from: data)
    }

    public func encoded() -> Data { (try? Self.encoder.encode(self)) ?? Data() }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = .sortedKeys
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    // MARK: Samples

    /// Shown in the widget gallery.
    public static let sample = InsightsSnapshot(
        generatedAt: Date(), todaySeconds: 2 * 3600 + 42 * 60, averageSeconds: 2 * 3600 + 5 * 60,
        blocks: 4, deepBlocks: 2, focusQuality: 4.1, interruptions: 2, streak: 5,
        week: zip(["M", "T", "W", "T", "F", "S", "S"], [2.1, 3.4, 1.2, 2.8, 0.6, 1.9, 2.7]).enumerated().map { i, d in
            Day(label: d.0, seconds: d.1 * 3600, isToday: i == 6)
        },
        tags: [Slice(name: "Macroeconomics", colorHex: "#E5484D", seconds: 5400),
               Slice(name: "Slythos", colorHex: "#00F2FE", seconds: 3600),
               Slice(name: "Admin", colorHex: "#A7F3D0", seconds: 720)],
        goals: [GoalLine(title: "12h a week on Macroeconomics", detail: "7.4h / 12h", fraction: 0.62, onPace: true),
                GoalLine(title: "Journal 5 of 7 days", detail: "4 / 5", fraction: 0.8, onPace: true)],
        insight: "Your peak hour is 10am", live: nil)

    /// Nothing written yet.
    public static let empty = InsightsSnapshot(
        generatedAt: .distantPast, todaySeconds: 0, averageSeconds: 0, blocks: 0, deepBlocks: 0, focusQuality: nil,
        interruptions: 0, streak: 0, week: [], tags: [], goals: [], insight: nil, live: nil)
}
