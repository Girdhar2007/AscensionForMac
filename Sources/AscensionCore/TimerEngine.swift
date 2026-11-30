import Foundation
import Observation

/// What the timer is doing right now. Persisted so a relaunch picks up exactly
/// where it left off; all elapsed time is derived from segment timestamps.
public struct ActiveTimer: Codable, Equatable, Sendable {
    /// `reflecting`: the block has ended and its break waits until you've filled in the reflection.
    public enum Phase: String, Codable, Sendable { case work, overtime, breakTime, reflecting }

    public var sessionID: UUID
    public var preset: Preset
    public var phase: Phase
    public var pausedAt: Date?
    public var breakStart: Date?
    public var breakPlannedSeconds: Double?
    /// Set while the user is away (an open idle segment).
    public var idleSince: Date?
    public var announcedWorkEnd = false
    public var announcedBreakEnd = false
    public var announcedLongPause = false

    public var isPaused: Bool { pausedAt != nil }
    public var isOnBreak: Bool { phase == .breakTime }
    public var isReflecting: Bool { phase == .reflecting }
    /// Focus time is running (or paused): not a break, not waiting on a reflection.
    public var isWorkPhase: Bool { phase == .work || phase == .overtime }
}

/// A stretch away from the keyboard waiting for keep / discard / re-tag.
public struct IdleGap: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID { segmentID }
    public var sessionID: UUID
    public var segmentID: UUID
    public var start: Date
    public var end: Date
    public var resumeKind: SegmentKind
    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

public enum TimerEvent: Equatable, Sendable {
    case workIntervalEnded(UUID)
    case breakEnded
    case longPause
    case sessionFinished(UUID)
    case idleReturned(IdleGap)
}

public enum IdleDecision: Sendable { case keep, discard, retag(UUID?) }

@Observable
public final class TimerEngine {
    public private(set) var active: ActiveTimer?
    public private(set) var session: Session?
    public private(set) var segments: [Segment] = []
    public private(set) var pendingIdle: IdleGap?

    @ObservationIgnored public var onEvent: ((TimerEvent) -> Void)?
    @ObservationIgnored private let store: Store
    @ObservationIgnored private let clock: () -> Date

    /// Completed work intervals in the current run, for long-break spacing.
    private var cycle: Int {
        get { store.value(CycleState.self, forKey: "cycle")?.count ?? 0 }
        set { store.setValue(CycleState(count: newValue, at: clock()), forKey: "cycle") }
    }
    private struct CycleState: Codable { var count: Int; var at: Date }

    public init(store: Store, clock: @escaping () -> Date = Date.init) {
        self.store = store
        self.clock = clock
        restore()
    }

    private var settings: AppSettings { store.settings }

    // MARK: Derived time

    public var isRunning: Bool { active != nil }

    /// Focused seconds (work + overtime) in the current session.
    public func workSeconds(now: Date? = nil) -> TimeInterval {
        let now = now ?? clock()
        return segments.filter { $0.kind.isWork }.reduce(0) { $0 + $1.duration(now: now) }
    }

    /// Seconds left in the work interval (negative in overtime); nil for Flowtime.
    public func workRemaining(now: Date? = nil) -> TimeInterval? {
        guard let planned = session?.plannedWorkSeconds else { return nil }
        return planned - workSeconds(now: now)
    }

    public func breakRemaining(now: Date? = nil) -> TimeInterval? {
        guard let a = active, a.isOnBreak, let start = a.breakStart, let planned = a.breakPlannedSeconds else { return nil }
        return planned - (now ?? clock()).timeIntervalSince(start)
    }

    /// When the current work interval will hit zero if nothing changes.
    public func projectedWorkEnd(now: Date? = nil) -> Date? {
        let now = now ?? clock()
        guard let a = active, a.phase == .work, !a.isPaused, a.idleSince == nil,
              let remaining = workRemaining(now: now), remaining > 0 else { return nil }
        return now.addingTimeInterval(remaining)
    }

    public func projectedBreakEnd(now: Date? = nil) -> Date? {
        let now = now ?? clock()
        guard let remaining = breakRemaining(now: now), remaining > 0 else { return nil }
        return now.addingTimeInterval(remaining)
    }

    /// Break length the next break would get if work ended now.
    public func nextBreakSeconds(now: Date? = nil) -> Double {
        guard let a = active else { return 0 }
        if a.preset.mode == .flowtime {
            let work = workSeconds(now: now)
            let minutes = (work / 60 / Double(max(1, settings.flowtimeBreakDivisor))).rounded()
            return max(1, minutes) * 60
        }
        let every = max(1, a.preset.longBreakEvery)
        let isLong = (cycle + 1) % every == 0
        return Double((isLong ? a.preset.longBreakMinutes : a.preset.shortBreakMinutes) * 60)
    }

    // MARK: Commands

    public func start(preset: Preset, tagID: UUID?, intention: String, secondaryTagIDs: [UUID] = [],
                      taskID: UUID? = nil, estimateMinutes: Double? = nil, experiment: String? = nil) throws {
        let now = clock()
        if active != nil { try stop(reason: nil) }
        // A run of Pomodoros continues if the last one ended within 30 minutes.
        if let last = store.value(CycleState.self, forKey: "cycle"), now.timeIntervalSince(last.at) > 30 * 60 {
            cycle = 0
        }
        let s = Session(start: now, mode: preset.mode, presetName: preset.name, primaryTagID: tagID,
                        secondaryTagIDs: secondaryTagIDs, intention: intention.trimmingCharacters(in: .whitespacesAndNewlines),
                        plannedWorkSeconds: preset.plannedWorkSeconds, taskID: taskID,
                        estimateMinutes: estimateMinutes, experiment: experiment)
        try store.save(s)
        try store.save(Segment(sessionID: s.id, kind: .work, start: now))
        var st = store.settings
        st.lastTagID = tagID
        st.lastSecondaryTagIDs = secondaryTagIDs
        st.lastPresetName = preset.name
        store.settings = st
        active = ActiveTimer(sessionID: s.id, preset: preset, phase: .work)
        reload()
    }

    public func pause(kind: InterruptionKind = .selfInitiated, reason: String? = nil) throws {
        guard var a = active, a.isWorkPhase, !a.isPaused else { return }
        let now = clock()
        closeOpenSegment(at: now)
        if a.idleSince != nil { a.idleSince = nil }
        try store.save(Segment(sessionID: a.sessionID, kind: .pause, start: now))
        try store.save(Interruption(sessionID: a.sessionID, at: now, kind: kind, reason: reason?.nilIfBlank))
        a.pausedAt = now
        a.announcedLongPause = false
        active = a
        reload()
    }

    public func resume() throws {
        guard var a = active, a.isPaused else { return }
        let now = clock()
        closeOpenSegment(at: now)
        try store.save(Segment(sessionID: a.sessionID, kind: a.phase == .overtime ? .overtime : .work, start: now))
        a.pausedAt = nil
        active = a
        reload()
    }

    public func togglePause() throws {
        guard let a = active, a.isWorkPhase else { return }
        if a.isPaused { try resume() } else { try pause() }
    }

    /// Adds time to the work interval. From overtime this turns the overrun back into planned work.
    public func extend(minutes: Int = 5) throws {
        guard var a = active, a.isWorkPhase, var s = session else { return }
        let now = clock()
        if a.phase == .overtime {
            s.plannedWorkSeconds = workSeconds(now: now) + Double(minutes * 60)
            if !a.isPaused {
                closeOpenSegment(at: now)
                try store.save(Segment(sessionID: s.id, kind: .work, start: now))
            }
            a.phase = .work
        } else {
            s.plannedWorkSeconds = (s.plannedWorkSeconds ?? workSeconds(now: now)) + Double(minutes * 60)
        }
        a.announcedWorkEnd = false
        try store.save(s)
        active = a
        reload()
    }

    /// Ends the work interval. `takeBreak` starts the break straight away, or with `deferBreak`
    /// holds it until `startPendingBreak()` (after the reflection is filled in).
    public func finishWork(takeBreak: Bool, reason: String? = nil, deferBreak: Bool = false) throws {
        guard var a = active, a.isWorkPhase, var s = session else { return }
        let now = clock()
        let breakSeconds = nextBreakSeconds(now: now)
        closeOpenSegment(at: now)
        let reachedPlan = (workRemaining(now: now) ?? 0) <= 1
        s.end = now
        s.outcome = reachedPlan ? .completed : .endedEarly
        s.outcomeReason = reachedPlan ? nil : reason?.nilIfBlank
        try store.save(s)
        if reachedPlan { cycle += 1 }
        if takeBreak, deferBreak {
            a.phase = .reflecting
            a.pausedAt = nil
            a.idleSince = nil
            a.breakStart = nil
            a.breakPlannedSeconds = breakSeconds
            a.announcedBreakEnd = false
            active = a
        } else if takeBreak {
            try store.save(Segment(sessionID: s.id, kind: .breakTime, start: now))
            a.phase = .breakTime
            a.pausedAt = nil
            a.idleSince = nil
            a.breakStart = now
            a.breakPlannedSeconds = breakSeconds
            a.announcedBreakEnd = false
            active = a
        } else {
            active = nil
        }
        reload()
        onEvent?(.sessionFinished(s.id))
    }

    /// Stops without a break.
    public func stop(reason: String?) throws {
        guard let a = active else { return }
        if a.isOnBreak || a.isReflecting { try endBreak() } else { try finishWork(takeBreak: false, reason: reason) }
    }

    /// Throws the block away as abandoned (kept for completion-rate stats).
    public func abandon(reason: String?) throws {
        guard let a = active, a.isWorkPhase, var s = session else { return }
        let now = clock()
        closeOpenSegment(at: now)
        s.end = now
        s.outcome = .abandoned
        s.outcomeReason = reason?.nilIfBlank
        try store.save(s)
        active = nil
        reload()
    }

    public func extendBreak(minutes: Int = 5) {
        guard var a = active, a.isOnBreak else { return }
        a.breakPlannedSeconds = (a.breakPlannedSeconds ?? 0) + Double(minutes * 60)
        a.announcedBreakEnd = false
        active = a
        persist()
    }

    /// Starts the break that was held while you filled in the reflection.
    public func startPendingBreak() throws {
        guard var a = active, a.isReflecting else { return }
        let now = clock()
        try store.save(Segment(sessionID: a.sessionID, kind: .breakTime, start: now))
        a.phase = .breakTime
        a.breakStart = now
        a.announcedBreakEnd = false
        active = a
        reload()
    }

    /// Ends (or skips) the break, or a break still waiting on the reflection, and goes idle.
    public func endBreak() throws {
        guard let a = active, a.isOnBreak || a.isReflecting else { return }
        closeOpenSegment(at: clock())
        store.setValue(CycleState(count: cycle, at: clock()), forKey: "cycle")
        active = nil
        reload()
    }

    // MARK: Idle & sleep

    /// Feed the seconds since the last keyboard/mouse input. Call every few seconds while running.
    public func observeIdle(secondsSinceInput: TimeInterval, threshold: TimeInterval) throws {
        guard var a = active, a.isWorkPhase, !a.isPaused, pendingIdle == nil else { return }
        let now = clock()
        if a.idleSince == nil, secondsSinceInput >= threshold {
            let since = max(now.addingTimeInterval(-secondsSinceInput), currentOpenSegment?.start ?? now)
            closeOpenSegment(at: since)
            try store.save(Segment(sessionID: a.sessionID, kind: .idle, start: since))
            a.idleSince = since
            active = a
            reload()
        } else if let since = a.idleSince, secondsSinceInput < threshold {
            let back = max(since, now.addingTimeInterval(-secondsSinceInput))
            guard let idle = closeOpenSegment(at: back) else { return }
            let resumeKind: SegmentKind = a.phase == .overtime ? .overtime : .work
            try store.save(Segment(sessionID: a.sessionID, kind: resumeKind, start: back))
            a.idleSince = nil
            active = a
            let gap = IdleGap(sessionID: a.sessionID, segmentID: idle.id, start: since, end: back, resumeKind: resumeKind)
            pendingIdle = gap
            reload()
            onEvent?(.idleReturned(gap))
        }
    }

    /// The Mac is going to sleep: everything from now is an idle gap.
    public func systemWillSleep() throws {
        guard var a = active, a.isWorkPhase, !a.isPaused, a.idleSince == nil else { return }
        let now = clock()
        closeOpenSegment(at: now)
        try store.save(Segment(sessionID: a.sessionID, kind: .idle, start: now))
        a.idleSince = now
        active = a
        reload()
    }

    public func resolveIdle(_ decision: IdleDecision) throws {
        guard let gap = pendingIdle else { return }
        pendingIdle = nil
        switch decision {
        case .keep:
            if var seg = store.segments(session: gap.sessionID).first(where: { $0.id == gap.segmentID }) {
                seg.kind = gap.resumeKind
                try store.save(seg)
            }
        case .discard:
            break
        case .retag(let tagID):
            try store.addManualBlock(tagID: tagID, start: gap.start, end: gap.end)
        }
        persist()
        reload()
    }

    // MARK: Ticking

    /// Call about once a second while running; emits events at most once per transition.
    public func tick() {
        guard var a = active else { return }
        let now = clock()
        var events: [TimerEvent] = []

        if a.phase == .work, !a.isPaused, a.idleSince == nil, let remaining = workRemaining(now: now), remaining <= 0 {
            // Split at the exact moment the plan ran out, even if we were asleep when it did.
            let crossing = max(currentOpenSegment?.start ?? now, now.addingTimeInterval(remaining))
            closeOpenSegment(at: crossing)
            try? store.save(Segment(sessionID: a.sessionID, kind: .overtime, start: crossing))
            a.phase = .overtime
            if !a.announcedWorkEnd { a.announcedWorkEnd = true; events.append(.workIntervalEnded(a.sessionID)) }
        }
        if a.isOnBreak, let remaining = breakRemaining(now: now), remaining <= 0, !a.announcedBreakEnd {
            a.announcedBreakEnd = true
            events.append(.breakEnded)
        }
        if let pausedAt = a.pausedAt, !a.announcedLongPause,
           now.timeIntervalSince(pausedAt) >= Double(settings.longPauseMinutes * 60) {
            a.announcedLongPause = true
            events.append(.longPause)
        }
        if a != active {
            active = a
            reload()
        }
        events.forEach { onEvent?($0) }
    }

    // MARK: Internals

    private var currentOpenSegment: Segment? { segments.last { $0.end == nil } }

    @discardableResult
    private func closeOpenSegment(at date: Date) -> Segment? {
        guard let id = active?.sessionID,
              var seg = store.segments(session: id).last(where: { $0.end == nil }) else { return nil }
        seg.end = max(seg.start, date)
        try? store.save(seg)
        return seg
    }

    /// Re-reads the current session after it was edited elsewhere.
    public func refresh() { reload() }

    private func reload() {
        if let id = active?.sessionID {
            session = store.session(id)
            segments = store.segments(session: id)
        } else {
            session = nil
            segments = []
        }
        persist()
    }

    private func persist() {
        store.setValue(active, forKey: "activeTimer")
        store.setValue(pendingIdle, forKey: "pendingIdle")
    }

    private func restore() {
        active = store.value(ActiveTimer.self, forKey: "activeTimer")
        pendingIdle = store.value(IdleGap.self, forKey: "pendingIdle")
        if let a = active, store.session(a.sessionID) == nil { active = nil }
        reload()
    }
}

extension String {
    public var nilIfBlank: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
