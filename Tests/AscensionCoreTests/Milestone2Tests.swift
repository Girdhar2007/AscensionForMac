import Foundation
import Testing
@testable import AscensionCore

@Suite struct GoalTests {
    // Wednesday 14 October 2026, 18:00 in a fixed zone; weeks start Monday the 12th.
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()
    var clock: DayClock { DayClock(dayStartHour: 4, timeZone: cal.timeZone) }
    func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: d, hour: h, minute: m))!
    }

    func work(_ tag: UUID, _ start: Date, minutes: Double) -> (Session, Segment) {
        let s = Session(start: start, end: start.addingTimeInterval(minutes * 60), mode: .custom, primaryTagID: tag,
                        outcome: .completed)
        return (s, Segment(sessionID: s.id, kind: .work, start: start, end: s.end!))
    }

    @Test func weeklyTimeGoalPaceAndRunway() {
        let study = Tag(name: "Study", colorHex: "#000")
        let macro = Tag(name: "Macro", parentID: study.id, colorHex: "#000")
        let goal = Goal(title: "12h Study", tagIDs: [study.id], target: 12, period: .week)
        // Mon 3h on Macro (child counts), Tue 2h on Study.
        let a = work(macro.id, date(12, 9), minutes: 180), b = work(study.id, date(13, 9), minutes: 120)
        var settings = AppSettings()
        settings.workingWindowStartMinutes = 8 * 60
        settings.workingWindowEndMinutes = 22 * 60
        let p = GoalMath.progress(goal, now: date(14, 15), clock: clock, settings: settings, tags: [study, macro],
                                  activity: Activity(sessions: [a.0, b.0], segments: [a.1, b.1], interruptions: []),
                                  journaled: [])
        #expect(abs(p.actual - 5) < 0.001)
        // 2.5 of 7 days elapsed (Wednesday half through its 8–22 window): expected = 12 × 2.5/7.
        #expect(abs(p.expected - 12 * 2.5 / 7) < 0.001)
        #expect(p.onPace)
        #expect(p.remainingDays == 5)
        #expect(abs((p.runwayPerDay ?? 0) - 7.0 / 5) < 0.001)
        #expect(p.projectedFinish != nil)
        #expect(p.series.count == 7)
    }

    @Test func restDaysDontCountTowardPace() {
        let tag = Tag(name: "Study", colorHex: "#000")
        let goal = Goal(title: "g", tagIDs: [tag.id], target: 10, period: .week)
        var settings = AppSettings()
        settings.restDays = [1, 7] // weekends
        let p = GoalMath.progress(goal, now: date(18, 12), clock: clock, settings: settings, tags: [tag],
                                  activity: Activity(sessions: [], segments: [], interruptions: []), journaled: [])
        // Sunday: all 5 weekdays have passed, so the full target is expected.
        #expect(abs(p.expected - 10) < 0.001)
        #expect(!p.onPace)
    }

    @Test func ceilingGoalFlagsNearCap() {
        let admin = Tag(name: "Admin", colorHex: "#000")
        let goal = Goal(direction: .ceiling, title: "Under 1h admin", tagIDs: [admin.id], target: 1, period: .day)
        let w = work(admin.id, date(14, 9), minutes: 50)
        let p = GoalMath.progress(goal, now: date(14, 12), clock: clock, settings: AppSettings(), tags: [admin],
                                  activity: Activity(sessions: [w.0], segments: [w.1], interruptions: []), journaled: [])
        #expect(p.onPace)
        #expect(p.nearCap)
    }

    @Test func journalHabitCountsDays() {
        let goal = Goal(kind: .journal, title: "Journal 5 of 7", target: 5, period: .week)
        let p = GoalMath.progress(goal, now: date(14, 21), clock: clock, settings: AppSettings(), tags: [],
                                  activity: Activity(sessions: [], segments: [], interruptions: []),
                                  journaled: ["2026-10-12", "2026-10-13"])
        #expect(p.actual == 2)
    }

    @Test func milestoneOverdue() {
        let goal = Goal(kind: .milestone, title: "Assignment", milestones: [
            Milestone(title: "Drafted", due: date(10, 12), doneAt: date(9, 12)),
            Milestone(title: "Reviewed", due: date(13, 12)),
            Milestone(title: "Submitted", due: date(20, 12)),
        ])
        let p = GoalMath.progress(goal, now: date(14, 12), clock: clock, settings: AppSettings(), tags: [],
                                  activity: Activity(sessions: [], segments: [], interruptions: []), journaled: [])
        #expect(p.milestonesDone == 1)
        #expect(p.overdueMilestones == 1)
        #expect(!p.onPace)
        #expect(p.nextMilestone?.title == "Reviewed")
    }

    @Test func pauseAndCheckInPersist() throws {
        let store = try Store.inMemory()
        let g = Goal(title: "g")
        try store.save(g)
        try store.setPaused(g.id, true)
        #expect(store.goal(g.id)?.status == .paused)
        try store.setPaused(g.id, false)
        #expect(store.goal(g.id)?.pausedRanges.first?.end != nil)
        try store.checkIn(g.id, decision: .drop, note: "Exams")
        #expect(store.goal(g.id)?.status == .dropped)
        #expect(store.checkIns(goal: g.id).first?.note == "Exams")
    }
}

@Suite struct JournalAndPlanningTests {
    @Test func journalRoundTripAndSearch() throws {
        let store = try Store.inMemory()
        var e = JournalEntry(dayKey: "2026-10-16")
        e.wins = "Finished the elasticity problem set"
        e.tomorrowTop3 = ["Read ch 8", "", ""]
        e.firstBlock = PlannedFirstBlock(intention: "Ch 8 summary", startMinutes: 540)
        try store.save(e)
        let back = store.journalEntry(dayKey: "2026-10-16")
        #expect(back?.wins == e.wins)
        #expect(back?.firstBlock?.startMinutes == 540)
        #expect(store.search("elastic").first?.kind == "journal")
        #expect(store.search("elastic", includeJournal: false).isEmpty)
        try store.save(Note(at: Date(), body: "Call the tutor about elasticity", sessionID: nil, dayKey: "2026-10-16"))
        #expect(store.search("tutor").first?.kind == "note")
    }

    @Test func mentionsMatchTags() {
        let tags = [Tag(name: "Study", colorHex: "#000"), Tag(name: "Slythos", colorHex: "#000")]
        let found = JournalDraft.mentionedTags(in: "Good #study day, little #slythos.", tags: tags)
        #expect(found.map(\.name) == ["Study", "Slythos"])
    }

    @Test func estimateCalibrationFromTasks() throws {
        let store = try Store.inMemory()
        let tag = Tag(name: "Study", colorHex: "#000")
        try store.save(tag)
        let now = Date()
        for i in 0..<3 {
            let t = TaskItem(title: "t\(i)", tagID: tag.id, estimatePomodoros: 2, doneAt: now)
            try store.save(t)
            let start = now.addingTimeInterval(-Double(i + 1) * 7200)
            var s = Session(start: start, end: start.addingTimeInterval(75 * 60), mode: .custom, primaryTagID: tag.id,
                            outcome: .completed)
            s.taskID = t.id
            try store.save(s)
            try store.save(Segment(sessionID: s.id, kind: .work, start: start, end: s.end!))
        }
        let stats = store.estimateStats(tagID: tag.id, now: now)
        #expect(stats.samples == 3)
        #expect(abs((stats.medianRatio ?? 0) - 1.5) < 0.01) // 75 min vs 2 × 25
    }

    @Test func purityUsesTagThenGlobalRules() {
        let study = Tag(name: "Study", colorHex: "#000")
        let rules = [OnTaskRule(tagID: study.id, pattern: "com.apple.Preview", onTask: true),
                     OnTaskRule(tagID: nil, pattern: "youtube.com", onTask: false)]
        let now = Date()
        let samples = [
            ActivitySample(at: now, seconds: 300, bundleID: "com.apple.Preview", appName: "Preview"),
            ActivitySample(at: now, seconds: 100, bundleID: "com.apple.Safari", appName: "Safari", url: "https://www.youtube.com/watch"),
        ]
        let r = FocusPurity.report(samples: samples, tagID: study.id, rules: rules, tags: [study])
        #expect(r.purity == 0.75)
        #expect(r.targets.first { $0.target == "youtube.com" }?.onTask == false)
        #expect(FocusPurity.switches(samples) == 1)
    }

    @Test func heatmapAttributesMinutesToHours() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let clock = DayClock(dayStartHour: 4, timeZone: cal.timeZone)
        let start = cal.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 9, minute: 30))! // Monday
        let s = Session(start: start, end: start.addingTimeInterval(3600), mode: .custom, primaryTagID: nil, outcome: .completed, focus: 4)
        let seg = Segment(sessionID: s.id, kind: .work, start: start, end: s.end!)
        let range = DateInterval(start: start.addingTimeInterval(-86400 * 3), duration: 7 * 86400)
        let cells = Insights.heatmap(.focusMinutes, range: range, activity: Activity(sessions: [s], segments: [seg], interruptions: []),
                                     clock: clock, weekStartsOn: 2, now: start.addingTimeInterval(7200))
        #expect(cells.first { $0.weekday == 0 && $0.hour == 9 }?.value == 30)
        #expect(cells.first { $0.weekday == 0 && $0.hour == 10 }?.value == 30)
    }

    @Test func experimentArmsByDate() {
        let clock = DayClock()
        let start = clock.interval(forDay: clock.dayDate(for: Date())).start.addingTimeInterval(3600)
        let e = Experiment(name: "Pomodoro vs Flowtime", armA: .init(label: "Pomodoro", presetName: "Pomodoro"),
                           armB: .init(label: "Flowtime", presetName: "Flowtime"), start: start, daysPerArm: 14)
        #expect(e.arm(at: start.addingTimeInterval(86400 * 3), clock: clock) == "A")
        #expect(e.arm(at: start.addingTimeInterval(86400 * 15), clock: clock) == "B")
        #expect(e.arm(at: start.addingTimeInterval(86400 * 29), clock: clock) == nil)
    }

    @Test func oldSettingsStillDecode() {
        let s = Store.decodeSettings(#"{"idleMinutes": 7, "lastPresetName": "50/10"}"#)
        #expect(s.idleMinutes == 7)
        #expect(s.lastPresetName == "50/10")
        #expect(s.weekStartsOn == 2)
    }

    @Test func reportsAreEncodable() throws {
        let store = try Store.inMemory()
        try store.seedTagsIfEmpty()
        try store.addManualBlock(tagID: store.tags().first?.id, start: Date().addingTimeInterval(-3600), end: Date())
        let r = Reports(store: store)
        let day = r.day(r.day("today")!)
        #expect(day.focusMinutes > 0)
        _ = try JSONEncoder().encode(r.range(from: r.day("yesterday")!, to: r.day("today")!, tag: "study"))
        #expect(r.tagFilter("Study")?.count == 2)
    }
}

@Suite struct CustomDurationTests {
    @Test func wheelDurationsRoundTripThroughPresetName() {
        let p = Preset.custom(minutes: 40)
        #expect(p.name == "40 min")
        #expect(p.plannedWorkSeconds == 2400)
        #expect(p.shortBreakMinutes == 8)
        #expect(Preset.custom(minutes: 1).shortBreakMinutes == 1)
        #expect(AppSettings().preset(named: "40 min") == p)
    }
}

@Suite struct TagOrderingTests {
    @Test func addMoveAndSort() throws {
        let store = try Store.inMemory()
        let b = try store.addTag(name: "Bravo")
        let a = try store.addTag(name: "Alpha")
        let c = try store.addTag(name: "Charlie")
        let child = try store.addTag(name: "Child", parentID: a.id)
        #expect(store.tags().filter { $0.parentID == nil }.map(\.name) == ["Bravo", "Alpha", "Charlie"])
        #expect(child.parentID == a.id && child.sortOrder == 0)

        try store.moveTag(c.id, by: -2)
        #expect(store.tags().filter { $0.parentID == nil }.map(\.name) == ["Charlie", "Bravo", "Alpha"])

        try store.sortTags(by: .name)
        #expect(store.tags().filter { $0.parentID == nil }.map(\.name) == ["Alpha", "Bravo", "Charlie"])

        // Bravo has the most recent time, then Alpha via its child.
        let now = Date()
        try store.addManualBlock(tagID: b.id, start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-3600))
        try store.addManualBlock(tagID: child.id, start: now.addingTimeInterval(-3000), end: now.addingTimeInterval(-2400))
        try store.sortTags(by: .usage, now: now)
        #expect(store.tags().filter { $0.parentID == nil }.map(\.name) == ["Bravo", "Alpha", "Charlie"])
    }
}

@Suite struct TagDeleteTests {
    @Test func deletingAParentKeepsChildrenAndSessions() throws {
        let store = try Store.inMemory()
        let parent = try store.addTag(name: "Study")
        let child = try store.addTag(name: "Macro", parentID: parent.id)
        let s = try store.addManualBlock(tagID: parent.id, start: Date().addingTimeInterval(-600), end: Date())
        try store.deleteTag(parent.id)
        #expect(store.tags().first { $0.id == child.id }?.parentID == nil)
        #expect(store.session(s.id) != nil)
        #expect(store.session(s.id)?.primaryTagID == nil)
    }
}

@Suite struct SoundTests {
    let tracks = [
        RecordingTrack(relativePath: "Study_Beats/Focused Studying (25 Minutes) - Beats.mp3", duration: 1500),
        RecordingTrack(relativePath: "Study_Beats/Focused Studying (30 Minutes) - Beats.mp3", duration: 1800),
        RecordingTrack(relativePath: "Study_Beats/Focused Studying (60 Minutes) - Beats.mp3", duration: 3600),
        RecordingTrack(relativePath: "Study_Beats/Focused Studying (90 Minutes) - Beats.mp3", duration: 5400),
        RecordingTrack(relativePath: "Body_Scan/Body Scan Exercise - Jody Hatton.mp3", duration: 1020),
    ]

    @Test func choiceRoundTrips() {
        for c in [SoundChoice.none, .soundscape("Rain"), .recording("A/b - c.mp3"), .folder("Study_Beats")] {
            #expect(SoundChoice(c.raw) == c)
        }
    }

    @Test func titleAndArtistSplit() {
        let t = tracks[4]
        #expect(t.folder == "Body_Scan")
        #expect(t.title == "Body Scan Exercise")
        #expect(t.artist == "Jody Hatton")
        #expect(RecordingTrack.displayName(forFolder: "Study_Beats_Only_(No_Vocal_Prompts)") == "Study Beats Only (No Vocal Prompts)")
    }

    @Test func folderPicksTheTrackThatFitsTheBlock() {
        let study = SoundChoice.folder("Study_Beats")
        #expect(SoundMatching.resolve(study, tracks: tracks, blockMinutes: 25)?.minutes == 25)
        #expect(SoundMatching.resolve(study, tracks: tracks, blockMinutes: 40)?.minutes == 60)
        #expect(SoundMatching.resolve(study, tracks: tracks, blockMinutes: 50)?.minutes == 60)
        #expect(SoundMatching.resolve(study, tracks: tracks, blockMinutes: 90)?.minutes == 90)
        #expect(SoundMatching.resolve(study, tracks: tracks, blockMinutes: nil)?.minutes == 90)
        #expect(SoundMatching.resolve(.recording(tracks[4].relativePath), tracks: tracks, blockMinutes: 25)?.title == "Body Scan Exercise")
    }
}

@Suite struct DragNestAndTilesTests {
    @Test func setParentNestsAndRefusesCycles() throws {
        let store = try Store.inMemory()
        let a = try store.addTag(name: "A")
        let b = try store.addTag(name: "B")
        #expect(try store.setParent(b.id, to: a.id))
        #expect(store.tags().first { $0.id == b.id }?.parentID == a.id)
        #expect(try store.setParent(a.id, to: b.id) == false)   // A can't go under its own child
        #expect(try store.setParent(a.id, to: a.id) == false)
        #expect(try store.setParent(b.id, to: nil))
        #expect(store.tags().first { $0.id == b.id }?.parentID == nil)
    }

    @Test func journalTilesPersist() throws {
        let store = try Store.inMemory()
        var e = JournalEntry(dayKey: "2026-10-17")
        e.tiles = ["done", "notes"]
        try store.save(e)
        #expect(store.journalEntry(dayKey: "2026-10-17")?.tiles == ["done", "notes"])
        #expect(store.db.userVersion == Store.schemaVersion)
    }
}

@Suite struct RoundsTests {
    @Test func customFocusAndBreak() throws {
        let p = Preset.custom(minutes: 40, breakMinutes: 8)
        #expect(p.name == "40/8")
        #expect(AppSettings().preset(named: "40/8") == p)

        // Every break in a run is the chosen length (no long break).
        let (_, engine, clock) = try makeEngine()
        for _ in 0..<5 {
            try engine.start(preset: p, tagID: nil, intention: "")
            clock.advance(minutes: 40)
            engine.tick()
            try engine.finishWork(takeBreak: true)
            #expect(approx(engine.active?.breakPlannedSeconds, 8 * 60))
            clock.advance(minutes: 8)
            try engine.endBreak()
        }
    }
}

@Suite struct MultiTagTests {
    @Test func timeCountsTowardEveryTag() throws {
        let (store, engine, clock) = try makeEngine()
        let study = try store.addTag(name: "Study")
        let slythos = try store.addTag(name: "Slythos")
        try engine.start(preset: .pomodoro, tagID: study.id, intention: "", secondaryTagIDs: [slythos.id])
        clock.advance(minutes: 25)
        engine.tick()
        try engine.finishWork(takeBreak: false)
        #expect(store.settings.lastSecondaryTagIDs == [slythos.id])
        let s = store.allSessions().first!
        #expect(s.allTagIDs == [study.id, slythos.id])
        let interval = DateInterval(start: s.start.addingTimeInterval(-60), end: clock.now.addingTimeInterval(60))
        let a = store.activity(in: interval)
        let sum = Metrics.summary(interval: interval, workingWindow: nil, sessions: a.sessions, segments: a.segments,
                                  interruptions: a.interruptions, settings: AppSettings(), now: clock.now)
        #expect(approx(sum.secondsByTag[study.id], 1500))
        #expect(approx(sum.secondsByTag[slythos.id], 1500))
        #expect(approx(sum.focusSeconds, 1500))   // the total counts it once
        let goal = Goal(title: "Slythos", tagIDs: [slythos.id], target: 10)
        #expect(approx(store.progress(of: goal, now: clock.now).actual, 25.0 / 60))
        let day = DayClock().dayDate(for: s.start)
        #expect(Reports(store: store, now: clock.now).sessions(from: day, to: day, tag: "Slythos").count == 1)
        #expect(Reports(store: store, now: clock.now).sessions(from: day, to: day).first?.tag == "Study, Slythos")
    }
}

@Suite struct ICalendarTests {
    let sydney = TimeZone(identifier: "Australia/Sydney")!
    let ics = """
    BEGIN:VCALENDAR\r
    BEGIN:VEVENT\r
    UID:lecture-1@google.com\r
    DTSTART;TZID=Australia/Sydney:20261012T090000\r
    DTEND;TZID=Australia/Sydney:20261012T110000\r
    RRULE:FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20261031T000000Z\r
    EXDATE;TZID=Australia/Sydney:20261021T090000\r
    SUMMARY:Macroeconomics lecture\\, week 10\r
    BEGIN:VALARM\r
    TRIGGER:-PT10M\r
    END:VALARM\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:meet-2@google.com\r
    DTSTART:20261016T013000Z\r
    DURATION:PT45M\r
    SUMMARY:Slythos standup with a very long title that\r
      folds onto the next line\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:allday@google.com\r
    DTSTART;VALUE=DATE:20261016\r
    SUMMARY:Holiday\r
    END:VEVENT\r
    END:VCALENDAR\r
    """

    func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = sydney
        return c.date(from: DateComponents(year: 2026, month: 10, day: d, hour: h, minute: m))!
    }

    @Test func weeklyRepeatsWithExceptionsFoldingAndAllDay() {
        let range = DateInterval(start: date(12, 0), end: date(31, 0))
        let events = ICalendar.events(in: ics, range: range, defaultTimeZone: sydney)
        let lectures = events.filter { $0.title.hasPrefix("Macroeconomics") }
        // Mon 12, Wed 14, Mon 19, (Wed 21 excluded), Mon 26, Wed 28.
        #expect(lectures.map(\.start) == [date(12, 9), date(14, 9), date(19, 9), date(26, 9), date(28, 9)])
        #expect(lectures.first?.title == "Macroeconomics lecture, week 10")
        #expect(lectures.first.map { $0.end.timeIntervalSince($0.start) } == 7200)
        let standup = events.first { $0.title.hasPrefix("Slythos") }
        #expect(standup?.title == "Slythos standup with a very long title that folds onto the next line")
        #expect(standup?.start == date(16, 12, 30))           // 01:30 UTC = 12:30 Sydney (AEDT)
        #expect(standup.map { $0.end.timeIntervalSince($0.start) } == 2700)
        #expect(!events.contains { $0.title == "Holiday" })
    }
}

/// Each setting that changes behaviour, changed and checked.
@Suite struct SettingsEffectTests {
    @Test func longPauseAndFlowtimeDivisor() throws {
        let (store, engine, clock) = try makeEngine()
        var s = store.settings
        s.longPauseMinutes = 2
        s.flowtimeBreakDivisor = 3
        store.settings = s
        var events: [TimerEvent] = []
        engine.onEvent = { events.append($0) }
        try engine.start(preset: .flowtime, tagID: nil, intention: "")
        try engine.pause()
        clock.advance(minutes: 2.5)
        engine.tick()
        #expect(events.contains(.longPause))
        try engine.resume()
        clock.advance(minutes: 30)
        try engine.finishWork(takeBreak: true)
        #expect(approx(engine.active?.breakPlannedSeconds, 10 * 60))   // 30 ÷ 3
    }

    @Test func dayStartWorkingWindowBlockSizeAndDeepBlocks() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let late = cal.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 2))!
        #expect(DayClock(dayStartHour: 4, timeZone: cal.timeZone).dayKey(for: late) == "2026-10-16")
        #expect(DayClock(dayStartHour: 0, timeZone: cal.timeZone).dayKey(for: late) == "2026-10-17")

        var settings = AppSettings()
        settings.workingWindowStartMinutes = 9 * 60
        settings.workingWindowEndMinutes = 17 * 60
        let clock = DayClock(dayStartHour: 4, timeZone: cal.timeZone)
        let day = clock.dayDate(for: late.addingTimeInterval(86400))
        #expect(clock.workingWindow(forDay: day, settings: settings).duration == 8 * 3600)
        let window = clock.workingWindow(forDay: day, settings: settings)
        #expect(DayTimeline.blocks(range: window, blockMinutes: 30, sessions: [], segments: [], interruptions: [], notes: [], now: window.end).count == 16)

        let start = window.start
        let s = Session(start: start, end: start.addingTimeInterval(40 * 60), mode: .custom, primaryTagID: nil, outcome: .completed)
        let seg = Segment(sessionID: s.id, kind: .work, start: start, end: s.end!)
        settings.deepBlockMinutes = 50
        #expect(Metrics.summary(interval: window, workingWindow: nil, sessions: [s], segments: [seg], interruptions: [],
                                settings: settings, now: window.end).deepBlocks == 0)
        settings.deepBlockMinutes = 30
        #expect(Metrics.summary(interval: window, workingWindow: nil, sessions: [s], segments: [seg], interruptions: [],
                                settings: settings, now: window.end).deepBlocks == 1)
    }

    @Test func weekStartAndRestDaysShapeGoals() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let clock = DayClock(dayStartHour: 4, timeZone: cal.timeZone)
        let wed = cal.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 12))!
        let goal = Goal(title: "g", period: .week)
        let monday = GoalMath.periodInterval(goal, containing: wed, clock: clock, weekStartsOn: 2)
        let sunday = GoalMath.periodInterval(goal, containing: wed, clock: clock, weekStartsOn: 1)
        #expect(cal.component(.weekday, from: monday.start) == 2)
        #expect(cal.component(.weekday, from: sunday.start) == 1)
        var settings = AppSettings()
        settings.restDays = [1, 7]
        let p = GoalMath.progress(Goal(title: "g", target: 10, period: .week), now: wed, clock: clock, settings: settings,
                                  tags: [], activity: Activity(sessions: [], segments: [], interruptions: []), journaled: [])
        #expect(p.series.filter { $0.expected > 0 }.count >= 3)
        #expect(abs((p.series.last?.expected ?? 0) - 10) < 0.001)
    }

    @Test func insightsWaitForMinDays() throws {
        let store = try Store.inMemory()
        let now = Date()
        for i in 0..<20 {
            let start = now.addingTimeInterval(-Double(i) * 3600 * 20)
            try store.addManualBlock(tagID: nil, start: start, end: start.addingTimeInterval(1800))
        }
        var settings = AppSettings()
        let a = store.activity(in: DateInterval(start: now.addingTimeInterval(-60 * 86400), end: now))
        settings.insightMinDays = 60
        #expect(Insights.rules(activity: a, settings: settings, clock: DayClock(), tags: [], estimate: nil, now: now).isEmpty)
    }
}

@Suite struct ChecklistTests {
    @Test func addIndentOutdentMoveAndTick() throws {
        let store = try Store.inMemory()
        let day = "2026-10-18"
        let a = try store.addTask("Essay", dayKey: day)
        let b = try store.addTask("Outline", dayKey: day)
        let c = try store.addTask("Draft intro", dayKey: day)
        let x = try store.addTask("Groceries", dayKey: day, after: a.id)       // inserted right after Essay
        #expect(store.checklist(dayKey: day).map(\.task.title) == ["Essay", "Groceries", "Outline", "Draft intro"])

        // Tab on Outline: becomes a sub-item of Groceries (the item above); move it under Essay instead by dragging.
        try store.moveTask(x.id, before: c.id)                                  // Essay, Outline, Groceries, Draft intro
        #expect(try store.indentTask(b.id))                                     // Outline under Essay
        #expect(try store.indentTask(c.id) == true)                             // Draft intro under Groceries
        try store.outdentTask(c.id)                                             // back out, after Groceries
        let rows = store.checklist(dayKey: day)
        #expect(rows.map(\.task.title) == ["Essay", "Outline", "Groceries", "Draft intro"])
        #expect(rows.map(\.depth) == [0, 1, 0, 0])
        #expect(rows.first?.childCount == 1)

        let sub = try store.addTask("Find sources", dayKey: day, parentID: a.id)
        #expect(store.checklist(dayKey: day).first { $0.task.id == sub.id }?.depth == 1)
        try store.setDone(a.id, true)
        let subs = store.checklist(dayKey: day).filter { $0.depth == 1 }
        #expect(subs.allSatisfy { $0.task.isDone })
        #expect(store.topTasks(dayKey: day).map(\.title) == ["Groceries", "Draft intro"])

        // Deleting a parent removes its sub-items.
        try store.deleteTask(a.id)
        #expect(!store.checklist(dayKey: day).contains { $0.task.title == "Find sources" })
    }

    @Test func carryOverAndGoalLinks() throws {
        let store = try Store.inMemory()
        let goal = Goal(title: "Assignment")
        try store.save(goal)
        let old = try store.addTask("Read paper", dayKey: "2026-10-16", goalID: goal.id)
        _ = try store.addTask("Notes", dayKey: "2026-10-16", parentID: old.id)
        _ = try store.addTask("Done already", dayKey: "2026-10-16")
        try store.setDone(store.checklist(dayKey: "2026-10-16").last!.task.id, true)
        #expect(store.carriedOver(before: "2026-10-18").map(\.title) == ["Read paper"])
        try store.moveTasks([old.id], toDay: "2026-10-18")
        #expect(store.checklist(dayKey: "2026-10-18").map(\.task.title) == ["Read paper", "Notes"])
        #expect(store.checklist(goalID: goal.id).map(\.task.title) == ["Read paper", "Notes"])
    }
}

@Suite struct WorkingWindowTests {
    @Test func windowStaysInsideTheDay() {
        // Your saved 00:00–24:00 with a 4am day start becomes the whole day: 4am to 4am.
        #expect(DayClock.normalisedWindow(start: 0, end: 1440, dayStartHour: 4) == (240, 1440))   // 4am to midnight
        #expect(DayClock.normalisedWindow(start: 8 * 60, end: 22 * 60, dayStartHour: 4) == (480, 1320))
        #expect(DayClock.normalisedWindow(start: 9 * 60, end: 1 * 60, dayStartHour: 4) == (540, 1500))   // 9am to 1am
        #expect(DayClock.normalisedWindow(start: 240, end: 1680, dayStartHour: 4) == (240, 1680))       // whole day
        #expect(DayClock.normalisedWindow(start: 600, end: 600, dayStartHour: 4) == (600, 1680))         // end before start
    }
}

@Suite struct JournalTopicTests {
    @Test func topicsRoundTripAndCountAsWriting() throws {
        let store = try Store.inMemory()
        var e = JournalEntry(dayKey: "2026-11-09")
        #expect(e.isEmpty)
        let topic = JournalTopic(kind: .custom, title: "Exam plan")
        e.topics = [topic]
        e.tiles = ["wins", topic.tileKey]
        #expect(e.isEmpty)  // a topic with nothing written yet isn't writing
        e.topics[0].text = "Two past papers"
        #expect(!e.isEmpty)
        #expect(e.fullText.contains("Exam plan: Two past papers"))
        try store.save(e)
        let loaded = store.journalEntry(dayKey: "2026-11-09")
        #expect(loaded?.topics == e.topics)
        #expect(loaded?.tiles == ["wins", topic.tileKey])
        #expect(store.search("papers", includeJournal: true).contains { $0.kind == "journal" })
    }
}
