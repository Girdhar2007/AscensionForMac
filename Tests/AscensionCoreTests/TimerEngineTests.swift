import Foundation
import Testing
@testable import AscensionCore

/// A clock the tests move by hand.
final class FakeClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(minutes: Double) { now = now.addingTimeInterval(minutes * 60) }
    func advance(seconds: Double) { now = now.addingTimeInterval(seconds) }
}

/// Dates round-trip through SQLite as epoch doubles, so compare with a tolerance.
func approx(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.001 } ?? false }

func makeEngine() throws -> (Store, TimerEngine, FakeClock) {
    let store = try Store.inMemory()
    let clock = FakeClock()
    let engine = TimerEngine(store: store, clock: { clock.now })
    return (store, engine, clock)
}

@Suite struct TimerEngineTests {
    @Test func countdownUsesAbsoluteTimes() throws {
        let (_, engine, clock) = try makeEngine()
        try engine.start(preset: .pomodoro, tagID: nil, intention: "Draft intro")
        clock.advance(minutes: 10)
        #expect(approx(engine.workRemaining(), 15 * 60))
        #expect(engine.session?.intention == "Draft intro")
    }

    @Test func pauseStopsTheClockAndLogsInterruption() throws {
        let (store, engine, clock) = try makeEngine()
        try engine.start(preset: .pomodoro, tagID: nil, intention: "")
        clock.advance(minutes: 5)
        try engine.pause(kind: .external, reason: "Phone")
        clock.advance(minutes: 3)
        #expect(engine.workSeconds() == 5 * 60)
        try engine.resume()
        clock.advance(minutes: 1)
        #expect(engine.workSeconds() == 6 * 60)
        let interruptions = store.interruptions(session: engine.session!.id)
        #expect(interruptions.count == 1)
        #expect(interruptions.first?.kind == .external)
        #expect(interruptions.first?.reason == "Phone")
    }

    @Test func longPauseAnnouncedOnce() throws {
        let (_, engine, clock) = try makeEngine()
        var events: [TimerEvent] = []
        engine.onEvent = { events.append($0) }
        try engine.start(preset: .pomodoro, tagID: nil, intention: "")
        try engine.pause()
        clock.advance(minutes: 6)
        engine.tick()
        engine.tick()
        #expect(events == [.longPause])
    }

    @Test func overtimeSplitsAtExactCrossingEvenAfterSleep() throws {
        let (_, engine, clock) = try makeEngine()
        var events: [TimerEvent] = []
        engine.onEvent = { events.append($0) }
        try engine.start(preset: .pomodoro, tagID: nil, intention: "")
        let started = clock.now
        clock.advance(minutes: 40) // no ticks in between, as if the app was suspended
        engine.tick()
        #expect(engine.active?.phase == .overtime)
        let overtime = engine.segments.first { $0.kind == .overtime }
        #expect(overtime?.start == started.addingTimeInterval(25 * 60))
        #expect(engine.workSeconds() == 40 * 60)
        #expect(events.count == 1)
    }

    @Test func extendFromOvertimeAddsFiveMinutes() throws {
        let (_, engine, clock) = try makeEngine()
        try engine.start(preset: .pomodoro, tagID: nil, intention: "")
        clock.advance(minutes: 26)
        engine.tick()
        try engine.extend(minutes: 5)
        #expect(engine.active?.phase == .work)
        #expect(approx(engine.workRemaining(), 5 * 60))
        clock.advance(minutes: 5)
        engine.tick()
        #expect(engine.active?.phase == .overtime)
    }

    @Test func finishingStartsBreakAndLongBreakEveryFourth() throws {
        let (store, engine, clock) = try makeEngine()
        var breaks: [Double] = []
        for _ in 0..<4 {
            try engine.start(preset: .pomodoro, tagID: nil, intention: "")
            clock.advance(minutes: 25)
            engine.tick()
            try engine.finishWork(takeBreak: true)
            breaks.append(engine.active?.breakPlannedSeconds ?? 0)
            clock.advance(minutes: 5)
            try engine.endBreak()
        }
        #expect(breaks == [300, 300, 300, 900])
        #expect(store.allSessions().allSatisfy { $0.outcome == .completed })
    }

    @Test func endingEarlyRecordsReason() throws {
        let (store, engine, clock) = try makeEngine()
        try engine.start(preset: .fiftyTen, tagID: nil, intention: "")
        clock.advance(minutes: 20)
        try engine.stop(reason: "Meeting")
        let s = store.allSessions().first!
        #expect(s.outcome == .endedEarly)
        #expect(s.outcomeReason == "Meeting")
        #expect(engine.active == nil)
    }

    @Test func flowtimeBreakIsAFifthOfWork() throws {
        let (_, engine, clock) = try makeEngine()
        try engine.start(preset: .flowtime, tagID: nil, intention: "")
        clock.advance(minutes: 50)
        engine.tick()
        #expect(engine.active?.phase == .work)
        try engine.finishWork(takeBreak: true)
        #expect(engine.active?.breakPlannedSeconds == 600)
        #expect(engine.active?.isOnBreak == true)
    }

    @Test func idleGapDiscardedIsNotWork() throws {
        let (_, engine, clock) = try makeEngine()
        var gaps: [IdleGap] = []
        engine.onEvent = { if case .idleReturned(let g) = $0 { gaps.append(g) } }
        try engine.start(preset: .fiftyTen, tagID: nil, intention: "")
        clock.advance(minutes: 10)
        try engine.observeIdle(secondsSinceInput: 180, threshold: 180) // away since minute 7
        clock.advance(minutes: 10)
        try engine.observeIdle(secondsSinceInput: 5, threshold: 180)
        #expect(gaps.count == 1)
        #expect(abs(gaps[0].duration - (13 * 60 - 5)) < 0.001)
        try engine.resolveIdle(.discard)
        #expect(abs(engine.workSeconds() - (7 * 60 + 5)) < 0.001)
    }

    @Test func idleGapKeptCountsAsWork() throws {
        let (_, engine, clock) = try makeEngine()
        try engine.start(preset: .fiftyTen, tagID: nil, intention: "")
        clock.advance(minutes: 10)
        try engine.observeIdle(secondsSinceInput: 180, threshold: 180)
        clock.advance(minutes: 10)
        try engine.observeIdle(secondsSinceInput: 0, threshold: 180)
        try engine.resolveIdle(.keep)
        #expect(engine.workSeconds() == 20 * 60)
    }

    @Test func idleGapRetaggedBecomesManualBlock() throws {
        let (store, engine, clock) = try makeEngine()
        let tag = Tag(name: "Admin", colorHex: "#999999")
        try store.save(tag)
        try engine.start(preset: .fiftyTen, tagID: nil, intention: "")
        clock.advance(minutes: 10)
        try engine.systemWillSleep()
        clock.advance(minutes: 30)
        try engine.observeIdle(secondsSinceInput: 1, threshold: 180)
        try engine.resolveIdle(.retag(tag.id))
        let manual = store.allSessions().first { $0.source == .manual }
        #expect(manual?.primaryTagID == tag.id)
        #expect(abs((manual?.end ?? .distantPast).timeIntervalSince(manual!.start) - (30 * 60 - 1)) < 0.001)
    }

    @Test func activeTimerSurvivesRelaunch() throws {
        let store = try Store.inMemory()
        let clock = FakeClock()
        let first = TimerEngine(store: store, clock: { clock.now })
        try first.start(preset: .pomodoro, tagID: nil, intention: "Survive")
        clock.advance(minutes: 12)
        let second = TimerEngine(store: store, clock: { clock.now })
        #expect(second.session?.intention == "Survive")
        #expect(approx(second.workRemaining(), 13 * 60))
    }

    @Test func startRemembersLastTagAndPreset() throws {
        let (store, engine, _) = try makeEngine()
        let id = UUID()
        try store.save(Tag(id: id, name: "Study", colorHex: "#0072B2"))
        try engine.start(preset: .fiftyTen, tagID: id, intention: "")
        #expect(store.settings.lastTagID == id)
        #expect(store.settings.lastPresetName == "50/10")
    }
}

@Suite struct DeferredBreakTests {
    @Test func breakWaitsForTheReflection() throws {
        let (store, engine, clock) = try makeEngine()
        try engine.start(preset: .custom(minutes: 25, breakMinutes: 5), tagID: nil, intention: "")
        clock.advance(minutes: 25)
        engine.tick()
        try engine.finishWork(takeBreak: true, deferBreak: true)
        #expect(engine.active?.isReflecting == true)
        #expect(engine.breakRemaining() == nil)
        let sid = engine.active!.sessionID
        clock.advance(minutes: 2)                          // filling in the reflection
        try engine.togglePause()                           // ignored while reflecting
        #expect(engine.active?.isPaused == false)
        try engine.startPendingBreak()
        #expect(engine.active?.isOnBreak == true)
        #expect(approx(engine.active?.breakPlannedSeconds, 300))
        let segs = store.segments(session: sid)
        #expect(segs.filter { $0.kind == .breakTime }.count == 1)
        // Work ended at 25 min; the break only starts after the 2 reflection minutes.
        let workEnd = segs.filter { $0.kind.isWork }.compactMap(\.end).max()!
        let breakStart = segs.first { $0.kind == .breakTime }!.start
        #expect(approx(breakStart.timeIntervalSince(workEnd), 120))
        clock.advance(minutes: 5)
        try engine.endBreak()
        #expect(engine.active == nil)
    }

    @Test func skippingTheBreakWhileReflecting() throws {
        let (_, engine, clock) = try makeEngine()
        try engine.start(preset: .pomodoro, tagID: nil, intention: "")
        clock.advance(minutes: 25)
        try engine.finishWork(takeBreak: true, deferBreak: true)
        try engine.stop(reason: nil)
        #expect(engine.active == nil)
    }
}
