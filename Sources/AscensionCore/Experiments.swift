import Foundation

/// A personal experiment: run arm A, then arm B, for `daysPerArm` days each, and compare.
public struct Experiment: Identifiable, Codable, Hashable, Sendable {
    public struct Arm: Codable, Hashable, Sendable {
        public var label: String
        /// The timer preset this arm uses.
        public var presetName: String

        public init(label: String, presetName: String) { self.label = label; self.presetName = presetName }
    }

    public enum Status: String, Codable, Sendable { case running, finished, cancelled }

    public var id: UUID
    public var name: String
    public var armA: Arm
    public var armB: Arm
    public var start: Date
    public var daysPerArm: Int
    public var status: Status

    public init(id: UUID = UUID(), name: String, armA: Arm, armB: Arm, start: Date, daysPerArm: Int = 14,
                status: Status = .running) {
        self.id = id; self.name = name; self.armA = armA; self.armB = armB; self.start = start
        self.daysPerArm = daysPerArm; self.status = status
    }

    /// "A", "B" or nil when not running at `date`.
    public func arm(at date: Date, clock: DayClock) -> String? {
        guard status == .running, date >= start else { return nil }
        let first = clock.dayDate(for: start), today = clock.dayDate(for: date)
        let days = clock.calendar.dateComponents([.day], from: first, to: today).day ?? 0
        switch days / max(1, daysPerArm) {
        case 0: return "A"
        case 1: return "B"
        default: return nil
        }
    }

    public func tag(arm: String) -> String { "\(id.uuidString):\(arm)" }

    public var end: Date { start.addingTimeInterval(Double(daysPerArm * 2) * 86400) }
}

public struct ArmResult: Sendable {
    public var label: String
    public var sessions: Int
    public var completionRate: Double?
    public var meanFocus: Double?
    public var meanEnergy: Double?
    public var focusMinutesPerDay: Double
}

public enum ExperimentMath {
    public static func results(_ e: Experiment, sessions: [Session], segments: [Segment], now: Date) -> [ArmResult] {
        let work = Dictionary(grouping: segments.filter { $0.kind.isWork }, by: \.sessionID)
            .mapValues { $0.reduce(0) { $0 + $1.duration(now: now) } }
        return [("A", e.armA), ("B", e.armB)].map { key, arm in
            let s = sessions.filter { $0.experiment == e.tag(arm: key) && $0.outcome != .running }
            let rated = s.compactMap(\.focus), energies = s.compactMap(\.energy)
            let minutes = s.reduce(0) { $0 + (work[$1.id] ?? 0) } / 60
            let armStart = e.start.addingTimeInterval(Double(key == "A" ? 0 : e.daysPerArm) * 86400)
            let elapsedDays = max(1, min(Double(e.daysPerArm), now.timeIntervalSince(armStart) / 86400))
            return ArmResult(label: "\(key): \(arm.label)", sessions: s.count,
                             completionRate: s.isEmpty ? nil : Double(s.filter { $0.outcome == .completed }.count) / Double(s.count),
                             meanFocus: rated.isEmpty ? nil : Double(rated.reduce(0, +)) / Double(rated.count),
                             meanEnergy: energies.isEmpty ? nil : Double(energies.reduce(0, +)) / Double(energies.count),
                             focusMinutesPerDay: now > armStart ? minutes / elapsedDays : 0)
        }
    }
}

extension Store {
    public func experiments() -> [Experiment] {
        ((try? db.query("SELECT * FROM experiment ORDER BY start DESC")) ?? []).compactMap { r in
            guard let id = r.uuid("id"), let a = Self.decodeJSON(Experiment.Arm.self, r.string("arm_a")),
                  let b = Self.decodeJSON(Experiment.Arm.self, r.string("arm_b")), let start = r.date("start") else { return nil }
            return Experiment(id: id, name: r.string("name") ?? "", armA: a, armB: b, start: start,
                              daysPerArm: r.int("days_per_arm") ?? 14,
                              status: Experiment.Status(rawValue: r.string("status") ?? "") ?? .running)
        }
    }

    public func save(_ e: Experiment) throws {
        try db.run("INSERT OR REPLACE INTO experiment(id, name, arm_a, arm_b, start, days_per_arm, status) VALUES(?,?,?,?,?,?,?)",
                   [SQLValue(e.id), .text(e.name), .text(Self.encodeJSON(e.armA)), .text(Self.encodeJSON(e.armB)),
                    SQLValue(e.start), SQLValue(e.daysPerArm), .text(e.status.rawValue)])
        changed()
    }

    public func deleteExperiment(_ id: UUID) throws {
        try db.run("DELETE FROM experiment WHERE id = ?", [SQLValue(id)])
        changed()
    }

    /// The running experiment and today's arm, if any.
    public func activeExperiment(now: Date = Date()) -> (Experiment, String)? {
        let clock = DayClock(dayStartHour: settings.dayStartHour)
        for e in experiments() { if let arm = e.arm(at: now, clock: clock) { return (e, arm) } }
        return nil
    }

    public func experimentResults(_ e: Experiment, now: Date = Date()) -> [ArmResult] {
        let a = activity(in: DateInterval(start: e.start, end: max(e.start, min(now, e.end))))
        return ExperimentMath.results(e, sessions: a.sessions, segments: a.segments, now: now)
    }
}
