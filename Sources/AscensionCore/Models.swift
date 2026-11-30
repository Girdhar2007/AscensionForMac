import Foundation

// Raw events, not totals: every metric is recomputed from sessions, segments,
// interruptions and notes. All instants are absolute (`Date` = UTC); each
// session also records the time zone it was captured in.

public enum TimerMode: String, Codable, Sendable, CaseIterable {
    case pomodoro, custom, flowtime, manual
}

public enum SessionOutcome: String, Codable, Sendable, CaseIterable {
    case running, completed, endedEarly, abandoned
}

public enum SessionSource: String, Codable, Sendable {
    case timer, manual, auto
}

public enum SegmentKind: String, Codable, Sendable, CaseIterable {
    case work, breakTime = "break", pause, idle, overtime

    /// Segments that count as focused work time.
    public var isWork: Bool { self == .work || self == .overtime }
}

public enum InterruptionKind: String, Codable, Sendable, CaseIterable {
    case selfInitiated = "self", external
}

public struct Tag: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var parentID: UUID?
    public var colorHex: String
    public var icon: String
    public var archived: Bool
    public var sortOrder: Int

    public init(id: UUID = UUID(), name: String, parentID: UUID? = nil, colorHex: String,
                icon: String = "circle.fill", archived: Bool = false, sortOrder: Int = 0) {
        self.id = id; self.name = name; self.parentID = parentID; self.colorHex = colorHex
        self.icon = icon; self.archived = archived; self.sortOrder = sortOrder
    }
}

public struct Session: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var start: Date
    /// When work stopped. A break that follows belongs to the session but sits after `end`.
    public var end: Date?
    public var timeZoneID: String
    public var mode: TimerMode
    public var presetName: String?
    public var primaryTagID: UUID?
    public var secondaryTagIDs: [UUID]
    public var intention: String
    public var plannedWorkSeconds: Double?
    public var outcome: SessionOutcome
    public var outcomeReason: String?
    public var focus: Int?
    public var energy: Int?
    public var intentionDone: Bool?
    public var reflection: String?
    public var source: SessionSource
    public var taskID: UUID?
    public var estimateMinutes: Double?
    /// Experiment arm this session ran under, e.g. "<experiment id>:A".
    public var experiment: String?

    public init(id: UUID = UUID(), start: Date, end: Date? = nil,
                timeZoneID: String = TimeZone.current.identifier, mode: TimerMode,
                presetName: String? = nil, primaryTagID: UUID?, secondaryTagIDs: [UUID] = [],
                intention: String = "", plannedWorkSeconds: Double? = nil,
                outcome: SessionOutcome = .running, outcomeReason: String? = nil,
                focus: Int? = nil, energy: Int? = nil, intentionDone: Bool? = nil,
                reflection: String? = nil, source: SessionSource = .timer, taskID: UUID? = nil,
                estimateMinutes: Double? = nil, experiment: String? = nil) {
        self.id = id; self.start = start; self.end = end; self.timeZoneID = timeZoneID
        self.mode = mode; self.presetName = presetName; self.primaryTagID = primaryTagID
        self.secondaryTagIDs = secondaryTagIDs; self.intention = intention
        self.plannedWorkSeconds = plannedWorkSeconds; self.outcome = outcome
        self.outcomeReason = outcomeReason; self.focus = focus; self.energy = energy
        self.intentionDone = intentionDone; self.reflection = reflection; self.source = source
        self.taskID = taskID; self.estimateMinutes = estimateMinutes; self.experiment = experiment
    }

    /// Main tag first, then the others; no duplicates.
    public var allTagIDs: [UUID] {
        var ids: [UUID] = primaryTagID.map { [$0] } ?? []
        for t in secondaryTagIDs where !ids.contains(t) { ids.append(t) }
        return ids
    }

    public var needsReflection: Bool {
        source == .timer && outcome != .running && outcome != .abandoned && focus == nil
    }
}

public struct Segment: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var kind: SegmentKind
    public var start: Date
    public var end: Date?

    public init(id: UUID = UUID(), sessionID: UUID, kind: SegmentKind, start: Date, end: Date? = nil) {
        self.id = id; self.sessionID = sessionID; self.kind = kind; self.start = start; self.end = end
    }

    public func duration(now: Date) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }
}

public struct Interruption: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var sessionID: UUID?
    public var at: Date
    public var kind: InterruptionKind
    public var reason: String?

    public init(id: UUID = UUID(), sessionID: UUID?, at: Date, kind: InterruptionKind, reason: String? = nil) {
        self.id = id; self.sessionID = sessionID; self.at = at; self.kind = kind; self.reason = reason
    }
}

public struct Note: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var at: Date
    public var body: String
    public var sessionID: UUID?
    public var dayKey: String
    /// A parking-lot item waiting in the inbox until the block ends.
    public var parked: Bool

    public init(id: UUID = UUID(), at: Date, body: String, sessionID: UUID?, dayKey: String, parked: Bool = false) {
        self.id = id; self.at = at; self.body = body; self.sessionID = sessionID
        self.dayKey = dayKey; self.parked = parked
    }
}

public struct Preset: Identifiable, Codable, Hashable, Sendable {
    public var id: String { name }
    public var name: String
    public var mode: TimerMode
    public var workMinutes: Int
    public var shortBreakMinutes: Int
    public var longBreakMinutes: Int
    public var longBreakEvery: Int

    public init(name: String, mode: TimerMode, workMinutes: Int, shortBreakMinutes: Int,
                longBreakMinutes: Int = 15, longBreakEvery: Int = 4) {
        self.name = name; self.mode = mode; self.workMinutes = workMinutes
        self.shortBreakMinutes = shortBreakMinutes; self.longBreakMinutes = longBreakMinutes
        self.longBreakEvery = longBreakEvery
    }

    public var plannedWorkSeconds: Double? { mode == .flowtime ? nil : Double(workMinutes * 60) }

    public var label: String {
        mode == .flowtime ? "Flowtime" : "\(workMinutes)/\(shortBreakMinutes)"
    }

    public static let pomodoro = Preset(name: "Pomodoro", mode: .pomodoro, workMinutes: 25, shortBreakMinutes: 5)
    public static let fiftyTen = Preset(name: "50/10", mode: .custom, workMinutes: 50, shortBreakMinutes: 10,
                                        longBreakMinutes: 20, longBreakEvery: 3)
    public static let ninetyTwenty = Preset(name: "90/20", mode: .custom, workMinutes: 90, shortBreakMinutes: 20,
                                            longBreakMinutes: 30, longBreakEvery: 2)
    public static let flowtime = Preset(name: "Flowtime", mode: .flowtime, workMinutes: 0, shortBreakMinutes: 0)

    /// A one-off countdown of any length, e.g. "40 min": a break of a fifth of the work, a long break every 4th.
    public static func custom(minutes: Int) -> Preset {
        let m = max(1, minutes)
        let short = max(1, Int((Double(m) / 5).rounded()))
        return Preset(name: "\(m) min", mode: .custom, workMinutes: m, shortBreakMinutes: short,
                      longBreakMinutes: max(5, short * 3), longBreakEvery: 4)
    }

    /// Focus and break lengths picked on the wheels, saved as "40/8". Every break is the same length.
    public static func custom(minutes: Int, breakMinutes: Int) -> Preset {
        let m = max(1, minutes), b = max(1, breakMinutes)
        return Preset(name: "\(m)/\(b)", mode: .custom, workMinutes: m, shortBreakMinutes: b,
                      longBreakMinutes: b, longBreakEvery: 1000)
    }
}

/// The thresholds every metric reads.
public struct AppSettings: Codable, Hashable, Sendable {
    public var dayStartHour = 4
    /// Minutes after midnight of the calendar day; may exceed 24h to run past midnight.
    public var workingWindowStartMinutes = 8 * 60
    public var workingWindowEndMinutes = 22 * 60
    public var blockMinutes = 15
    public var deepBlockMinutes = 50
    public var idleMinutes = 3
    /// Mark you away after `idleMinutes` without keyboard or mouse input.
    public var idleDetection = true
    public var longPauseMinutes = 5
    public var flowtimeBreakDivisor = 5
    public var insightMinDays = 14
    public var playSound = true
    public var presets: [Preset] = [.pomodoro, .fiftyTen, .ninetyTwenty, .flowtime]
    public var lastTagID: UUID?
    /// Extra tags picked alongside `lastTagID` for the next block.
    public var lastSecondaryTagIDs: [UUID] = []
    public var lastPresetName: String?
    /// 1 = Sunday … 2 = Monday (Calendar.firstWeekday).
    public var weekStartsOn = 2
    /// Minutes after midnight for the shutdown-ritual reminder; nil = off.
    public var shutdownReminderMinutes: Int?
    /// Journal text stays out of exports and the MCP server unless this is on.
    public var shareJournal = false
    /// Weekdays (1 = Sunday … 7 = Saturday) that don't count against pace or streaks.
    public var restDays: [Int] = []
    public var morningReminderMinutes: Int?
    /// Weekday the weekly review appears on (1 = Sunday).
    public var weeklyReviewWeekday = 1
    public var journalLock = false
    public var journalPrompts: [String] = JournalPrompts.library
    public var hiddenJournalSections: [String] = []
    /// Journal tiles a new day starts with (the last set you used).
    public var journalTiles: [String] = ["morning", "done", "wins", "blockers", "mood", "top3"]
    /// EventKit calendar identifiers.
    public var calendarWriteBackID: String?
    public var calendarImportIDs: [String] = []
    /// iCal addresses to import from (e.g. Google Calendar's "secret address in iCal format").
    public var icalFeeds: [String] = []
    public var miniTimer = false
    /// Shortcuts to run when a work block starts or ends (e.g. to set a Slack status).
    public var startShortcut: String?
    public var endShortcut: String?
    /// Bundle IDs hidden or quit when a block starts.
    public var hideAppsOnStart: [String] = []
    public var quitAppsOnStart: [String] = []
    /// Soft blocking: these apps are hidden behind a cover while a block runs.
    public var blockingEnabled = false
    public var blockedApps: [String] = []
    public var blockedSites: [String] = []
    public var activitySampling = false
    public var captureWindowTitles = false
    public var sampleRetentionDays = 90
    public var frictionPauses = 2
    public var frictionSwitches = 12
    public var soundscape: String?
    public var soundscapeVolume = 0.35
    /// Folder of audio recordings (subfolders become categories); nil = look in the usual places.
    public var recordingsFolder: String?
    /// What plays during work blocks and breaks (see `SoundChoice`).
    public var focusSound: String?
    public var breakSound: String?
    public var loopRecordings = true
    public var recordingVolume = 0.8
    /// "ocean" (deep ocean, animated) or "system" (standard light/dark).
    public var theme = "ocean"
    public var animateBackground = true
    /// Also show Ascension in the Dock and ⌘-Tab, like a normal app.
    public var showInDock = false

    public init() {}

    public func preset(named name: String?) -> Preset {
        if let p = presets.first(where: { $0.name == name }) { return p }
        // Durations picked on the menu bar wheel are saved as "40 min".
        if let name, name.hasSuffix(" min"), let m = Int(name.dropLast(4)) { return .custom(minutes: m) }
        if let parts = name?.split(separator: "/"), parts.count == 2, let m = Int(parts[0]), let b = Int(parts[1]) {
            return .custom(minutes: m, breakMinutes: b)
        }
        return presets.first ?? .pomodoro
    }
}
