import Foundation
import Testing
@testable import AscensionCore

@Suite struct MetricsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    @Test func deepBlockToleratesShortPauseAndOneInterruption() {
        let sid = UUID()
        let segs = [
            Segment(sessionID: sid, kind: .work, start: at(0), end: at(30)),
            Segment(sessionID: sid, kind: .pause, start: at(30), end: at(31)),
            Segment(sessionID: sid, kind: .work, start: at(31), end: at(55)),
        ]
        let one = [Interruption(sessionID: sid, at: at(30), kind: .selfInitiated)]
        let stretches = Metrics.deepStretches(segments: segs, interruptions: one, now: at(60))
        #expect(stretches.count == 1)
        #expect(stretches[0].workSeconds == 54 * 60)
        #expect(stretches[0].interruptions == 1)
    }

    @Test func longPauseBreaksDeepBlock() {
        let sid = UUID()
        let segs = [
            Segment(sessionID: sid, kind: .work, start: at(0), end: at(30)),
            Segment(sessionID: sid, kind: .pause, start: at(30), end: at(35)),
            Segment(sessionID: sid, kind: .work, start: at(35), end: at(60)),
        ]
        #expect(Metrics.deepStretches(segments: segs, interruptions: [], now: at(60)).count == 2)
    }

    @Test func summaryCountsTagsDeepRatioAndFocusQuality() {
        let tagA = UUID(), tagB = UUID()
        let s1 = Session(start: at(0), end: at(50), mode: .custom, primaryTagID: tagA, plannedWorkSeconds: 3000, outcome: .completed, focus: 4)
        let s2 = Session(start: at(60), end: at(70), mode: .pomodoro, primaryTagID: tagB, plannedWorkSeconds: 1500, outcome: .endedEarly, focus: 2)
        let segs = [
            Segment(sessionID: s1.id, kind: .work, start: at(0), end: at(50)),
            Segment(sessionID: s1.id, kind: .breakTime, start: at(50), end: at(60)),
            Segment(sessionID: s2.id, kind: .work, start: at(60), end: at(70)),
        ]
        let interval = DateInterval(start: at(0), end: at(120))
        let sum = Metrics.summary(interval: interval, workingWindow: interval, sessions: [s1, s2], segments: segs,
                                  interruptions: [], settings: AppSettings(), now: at(120))
        #expect(sum.focusSeconds == 60 * 60)
        #expect(approx(sum.secondsByTag[tagA], 50 * 60))
        #expect(sum.deepBlocks == 1)
        #expect(sum.deepRatio == 50.0 / 60.0)
        #expect(sum.focusQuality == (4.0 * 50 + 2.0 * 10) / 60)
        #expect(sum.completionRate == 0.5)
        #expect(sum.untrackedSeconds == 50 * 60)
    }

    @Test func timelineMarksUntrackedAndDominantTag() {
        let tag = UUID()
        let s = Session(start: at(0), end: at(20), mode: .custom, primaryTagID: tag, outcome: .completed)
        let segs = [Segment(sessionID: s.id, kind: .work, start: at(0), end: at(20))]
        let blocks = DayTimeline.blocks(range: DateInterval(start: at(0), end: at(60)), blockMinutes: 15,
                                        sessions: [s], segments: segs, interruptions: [], notes: [], now: at(40))
        #expect(blocks.count == 4)
        #expect(blocks[0].tagID == tag)
        #expect(blocks[1].state == .tracked)
        #expect(blocks[2].state == .untracked)
        #expect(blocks[3].state == .future)
    }

    @Test func dayStartsAtFourAM() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let clock = DayClock(dayStartHour: 4, timeZone: cal.timeZone)
        let lateNight = cal.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 1, minute: 30))!
        let morning = cal.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 9))!
        #expect(clock.dayKey(for: lateNight) == "2026-10-16")
        #expect(clock.dayKey(for: morning) == "2026-10-17")
    }

    @Test func rootTagWalksHierarchy() {
        let study = Tag(name: "Study", colorHex: "#000")
        let macro = Tag(name: "Macro", parentID: study.id, colorHex: "#000")
        let tut = Tag(name: "Tutorial prep", parentID: macro.id, colorHex: "#000")
        #expect(Metrics.rootTagID(tut.id, tags: [study, macro, tut]) == study.id)
    }

    @Test func retimeTrimsSegments() throws {
        let store = try Store.inMemory()
        let s = try store.addManualBlock(tagID: nil, start: at(0), end: at(60))
        try store.retime(s.id, start: at(10), end: at(40))
        let segs = store.segments(session: s.id)
        #expect(segs.count == 1)
        #expect(segs[0].start == at(10) && segs[0].end == at(40))
        #expect(store.session(s.id)?.start == at(10))
    }

    @Test func exportRoundTripsAndCSVEscapes() throws {
        let store = try Store.inMemory()
        try store.seedTagsIfEmpty()
        try store.addManualBlock(tagID: store.tags().first?.id, start: at(0), end: at(30), intention: "Read, then \"summarise\"")
        let bundle = store.exportBundle()
        let csv = bundle.sessionsCSV()
        #expect(csv.contains("\"Read, then \"\"summarise\"\"\""))
        #expect(csv.contains(",30.0,"))
        let data = try bundle.json()
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        #expect(try dec.decode(ExportBundle.self, from: data).sessions.count == 1)
    }
}
