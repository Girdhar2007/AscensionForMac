#if DEBUG
import AppKit
import AscensionCore
import AscensionWidgetUI
import SwiftUI

/// `Ascension --snapshots <dir>` renders the main views against demo data to PNGs
/// (light and dark), for checking layout without clicking through the app.
enum DebugSnapshots {
    static func run(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("ascension-snapshots-\(UUID()).sqlite")
        let seedModel = AppModel(databaseURL: dbURL)
        seedDemoData(seedModel.store)
        // Reopen so the engine restores the demo's running session.
        let model = AppModel(databaseURL: dbURL)
        let session = model.store.allSessions().first { $0.focus != nil }!
        model.recordings.reload(chosen: nil)
        for t in model.recordings.tracks { print("track:", t.folder, "|", t.title, "|", t.minutes, "min") }
        for m in [25, 40, 60, 90] {
            let pick = SoundMatching.resolve(.folder("Study_Beats_Only_(No_Vocal_Prompts)"), tracks: model.recordings.tracks, blockMinutes: m)
            print("study beats for \(m) min ->", pick?.title ?? "none")
        }

        func out(_ name: String) -> URL { dir.appendingPathComponent(name + ".png") }
        let big = CGSize(width: 1180, height: 1000)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            render(MenuBarView(model: model), width: 340, appearance: appearance, to: out("menubar-\(name)"))
            render(TodayView(model: model), size: big, appearance: appearance, to: out("today-\(name)"))
        }
        render(QuickStartView(model: model, prefill: model.prefill()).padding(18).oceanThemed(model.settings, density: .compact),
               width: 480, appearance: .darkAqua, to: out("quickstart"))
        for section in [MainSection.today, .goals, .insights, .journal, .settings] {
            model.section = section
            render(MainWindow(model: model), size: CGSize(width: 1180, height: 820), appearance: .darkAqua,
                   to: out("ocean-" + section.rawValue.lowercased()))
        }
        model.section = .today
        render(MiniTimerView(model: model).padding(14), width: 240, appearance: .darkAqua, to: out("ocean-mini-timer"))
        let evening = model.clock.instant(on: model.clock.dayDate(for: Date()), minutes: 19 * 60)
        render(PlannedBlockEditor(model: model, block: PlannedBlock(dayKey: model.todayKey, start: evening, end: evening.addingTimeInterval(5400),
                                                                     tagID: model.tags.first?.id, intention: "Revise lecture notes")),
               width: 460, appearance: .darkAqua, to: out("plan-block"))
        render(WorkingHoursEditor(model: model).padding(16).frame(width: 380).oceanThemed(model.settings, density: .compact),
               width: 380, appearance: .darkAqua, to: out("working-hours"))
        render(Canvas { ctx, size in
            OceanScene.draw(in: &ctx, size: size, time: 4, density: .full)
            OceanScene.drawSharkBody(at: CGPoint(x: size.width * 0.45, y: size.height * 0.5), length: 280, time: 4,
                                     leftward: false, in: &ctx)
        }, size: CGSize(width: 900, height: 500), appearance: .darkAqua, to: out("ocean-shark"))
        render(ReflectionView(model: model, session: session).padding(18), width: 440, appearance: .aqua, to: out("reflection"))
        render(TagsView(model: model).oceanThemed(model.settings), size: CGSize(width: 900, height: 600), appearance: .darkAqua, to: out("tags"))
        render(TagQuickEditor(model: model, tag: model.tags.first!, onClose: nil).padding(16).oceanThemed(model.settings, density: .compact),
               width: 420, appearance: .darkAqua, to: out("tag-editor-ocean"))
        render(SessionEditor(model: model, session: session, isNew: false), width: 460, appearance: .darkAqua, to: out("editor"))
        render(PlanView(model: model), size: big, appearance: .aqua, to: out("plan"))
        render(JournalView(model: model).oceanThemed(model.settings), size: CGSize(width: 1100, height: 1300), appearance: .darkAqua, to: out("journal"))
        render(GoalsView(model: model), size: big, appearance: .aqua, to: out("goals"))
        render(GoalEditor(model: model, goal: model.store.goals().first!), width: 480, appearance: .darkAqua, to: out("goal-editor"))
        render(GoalEditor(model: model, goal: Goal(title: "", tagIDs: [], target: 10)), width: 480, appearance: .darkAqua, to: out("goal-new"))
        for tab in InsightsView.Tab.allCases {
            render(InsightsView(model: model, tab: tab), size: big, appearance: .aqua,
                   to: out("insights-" + tab.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")))
        }
        render(InsightsView(model: model, tab: .heatmap), size: big, appearance: .darkAqua, to: out("insights-heatmap-dark"))
        for tab in SettingsView.Tab.allCases {
            render(SettingsView(model: model, tab: tab), size: CGSize(width: 820, height: 1000), appearance: .aqua,
                   to: out("settings-" + tab.rawValue.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "&", with: "and")))
        }
        model.searchQuery = "elasticity"
        render(SearchView(model: model), size: CGSize(width: 900, height: 500), appearance: .aqua, to: out("search"))
        render(ShutdownRitualView(model: model, entry: .constant(model.store.journalEntry(dayKey: model.todayKey) ?? JournalEntry(dayKey: model.todayKey)),
                                  day: model.clock.dayDate(for: Date())), size: CGSize(width: 760, height: 560), appearance: .aqua, to: out("ritual"))
        render(WelcomeBackView(model: model, days: 4).padding(18), width: 440, appearance: .aqua, to: out("welcome-back"))
        render(MiniTimerView(model: model).padding(10), width: 220, appearance: .aqua, to: out("mini-timer"))
        for w in [700, 440, 360] {
            let size = CGSize(width: w, height: 900)
            render(TodayView(model: model), size: size, appearance: .aqua, to: out("narrow-\(w)-today"))
            render(PlanView(model: model), size: size, appearance: .aqua, to: out("narrow-\(w)-plan"))
            render(JournalView(model: model), size: size, appearance: .aqua, to: out("narrow-\(w)-journal"))
            render(GoalsView(model: model), size: size, appearance: .aqua, to: out("narrow-\(w)-goals"))
            render(InsightsView(model: model), size: size, appearance: .aqua, to: out("narrow-\(w)-insights"))
            render(SettingsView(model: model), size: size, appearance: .aqua, to: out("narrow-\(w)-settings"))
            render(TagsView(model: model), size: CGSize(width: w, height: 400), appearance: .aqua, to: out("narrow-\(w)-tags"))
        }
        render(MainWindow(model: model), size: CGSize(width: 640, height: 700), appearance: .aqua, to: out("window-640"))
        model.currentFocus = ""
        render(FocusIntention(model: model).padding(16).oceanThemed(model.settings, density: .compact), width: 340, appearance: .darkAqua, to: out("focus-empty"))
        model.currentFocus = "Finish the chapter 7 summary"
        render(FocusIntention(model: model).padding(16).oceanThemed(model.settings, density: .compact), width: 340, appearance: .darkAqua, to: out("focus-set"))
        render(VStack(alignment: .leading, spacing: 12) { FocusIntention(model: model); RoundsLauncher(model: model) }
                .padding(16).oceanThemed(model.settings, density: .compact), width: 340, appearance: .darkAqua, to: out("launcher"))
        render(TagBar(model: model).padding(16), width: 340, appearance: .aqua, to: out("tag-bar"))
        render(TagOrderEditor(model: model).padding(16), width: 340, appearance: .aqua, to: out("tag-order"))
        render(TagQuickEditor(model: model, tag: model.tags.first!, onClose: {}).padding(16), width: 340, appearance: .aqua, to: out("tag-edit"))
        render(TagQuickEditor(model: model, tag: model.tags.first!, onClose: {}).padding(16), width: 340, appearance: .darkAqua, to: out("tag-edit-dark"))
        render(RoundsLauncher(model: model).padding(16), width: 340, appearance: .darkAqua, to: out("duration-launcher-dark"))
        // Desktop widget, from this demo's data and the gallery sample.
        let demoSnap = WidgetBridge.snapshot(model, now: Date())
        for (name, size, dims) in [("small", InsightsWidgetSize.small, CGSize(width: 170, height: 170)),
                                   ("medium", .medium, CGSize(width: 364, height: 170)),
                                   ("large", .large, CGSize(width: 364, height: 382))] {
            for (label, snap) in [("demo", demoSnap), ("sample", InsightsSnapshot.sample)] {
                render(InsightsWidgetView(snapshot: snap, size: size).padding(16).frame(width: dims.width, height: dims.height)
                        .background(OceanWidgetBackground()).clipShape(RoundedRectangle(cornerRadius: 22)),
                       size: dims, appearance: .darkAqua, to: out("widget-\(name)-\(label)"))
            }
        }
        render(InsightsWidgetView(snapshot: .empty, size: .small, hasData: false).padding(16).frame(width: 170, height: 170)
                .background(OceanWidgetBackground()), size: CGSize(width: 170, height: 170), appearance: .darkAqua, to: out("widget-empty"))
        // Plan with an .ics file as a calendar source.
        let ics = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID()).ics")
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
        func icsTime(_ h: Int) -> String {
            fmt.string(from: model.clock.instant(on: model.clock.dayDate(for: Date()), minutes: h * 60))
                .replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "+0000", with: "Z")
        }
        let vevents = [("Macro lecture", 9, 11), ("Tutor call", 13, 14), ("Gym", 18, 19)].enumerated().map { i, e in
            "BEGIN:VEVENT\nUID:demo-\(i)\nSUMMARY:\(e.0)\nDTSTART:\(icsTime(e.1))\nDTEND:\(icsTime(e.2))\nEND:VEVENT"
        }.joined(separator: "\n")
        try? "BEGIN:VCALENDAR\n\(vevents)\nEND:VCALENDAR\n".write(to: ics, atomically: true, encoding: .utf8)
        render(PlanView(model: model), size: big, appearance: .darkAqua, to: out("plan-no-calendars"))
        model.updateSettings { $0.icalFeeds = [ics.absoluteString] }
        render(PlanView(model: model).oceanThemed(model.settings), size: CGSize(width: 1180, height: 1300), appearance: .darkAqua, to: out("plan-calendar"))
        try? FileManager.default.removeItem(at: ics)
        // Journal with dragged-in topics.
        var journal = model.store.journalEntry(dayKey: model.todayKey) ?? JournalEntry(dayKey: model.todayKey)
        let topicSession = JournalTopic(kind: .session, ref: session.id, title: "Macroeconomics · Read chapter 7", text: "Elasticity finally clicked.")
        let topicTag = JournalTopic(kind: .tag, ref: model.tags.first!.id, title: model.tags.first!.name)
        let topicCustom = JournalTopic(kind: .custom, title: "Exam plan", text: "Two past papers this week.")
        journal.topics = [topicSession, topicTag, topicCustom]
        journal.tiles = ["morning", topicSession.tileKey, topicTag.tileKey, "wins", topicCustom.tileKey, "mood"]
        try? model.store.save(journal)
        model.journalDay = nil
        render(JournalView(model: model).oceanThemed(model.settings), size: CGSize(width: 1180, height: 1200), appearance: .darkAqua, to: out("journal-topics"))
        render(JournalView(model: model), size: CGSize(width: 1180, height: 1200), appearance: .aqua, to: out("journal-topics-light"))
        // Timer states: waiting on the reflection, then a break that has run out.
        model.wireEngineEvents()
        model.runPlan = RunPlan(presetName: "25/5", rounds: 3, completed: 0)
        model.takeBreak()
        model.closePanel()
        render(MenuBarView(model: model), width: 340, appearance: .darkAqua, to: out("menubar-reflecting"))
        model.reflectionDone()
        render(MenuBarView(model: model), width: 340, appearance: .darkAqua, to: out("menubar-break"))
        try? FileManager.default.removeItem(at: dbURL)
        print("Snapshots written to \(dir.path)")
    }

    /// Seeds a fresh database with the demo day (for trying the MCP server).
    static func writeDemoDatabase(to url: URL) {
        try? FileManager.default.removeItem(at: url)
        let model = AppModel(databaseURL: url)
        seedDemoData(model.store)
        print("Demo database written to \(url.path)")
    }

    private static func render<V: View>(_ view: V, width: CGFloat? = nil, size: CGSize? = nil,
                                        appearance: NSAppearance.Name, to url: URL) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        var target = size ?? CGSize(width: width ?? 400, height: 400)
        if size == nil {
            host.frame.size = CGSize(width: target.width, height: 2000)
            host.layoutSubtreeIfNeeded()
            target.height = host.fittingSize.height
        }
        window.setContentSize(target)
        host.frame = CGRect(origin: .zero, size: target)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// A plausible day: a deep Macro block, a Slythos block, an Admin block cut short,
    /// a backfilled block, notes, and a session running now.
    private static func seedDemoData(_ store: Store) {
        func tag(_ name: String, under parent: UUID? = nil) -> UUID {
            store.tags().first { $0.name == name }?.id ?? (try! store.addTag(name: name, parentID: parent)).id
        }
        let study = tag("Study")
        let macro = tag("Macroeconomics", under: study)
        let slythos = tag("Slythos")
        let admin = tag("Admin")
        let clock = DayClock()
        let now = Date()
        let day = clock.dayDate(for: now)
        func t(_ h: Int, _ m: Int) -> Date { clock.instant(on: day, minutes: h * 60 + m) }

        func block(_ tag: UUID, _ start: Date, _ minutes: [(SegmentKind, Int)], outcome: SessionOutcome,
                   focus: Int?, intention: String, preset: Preset) {
            let end = start.addingTimeInterval(Double(minutes.filter { $0.0 != .breakTime }.reduce(0) { $0 + $1.1 } * 60))
            let s = Session(start: start, end: end, mode: preset.mode, presetName: preset.name, primaryTagID: tag,
                            intention: intention, plannedWorkSeconds: preset.plannedWorkSeconds, outcome: outcome,
                            focus: focus, energy: focus.map { max(1, $0 - 1) }, intentionDone: outcome == .completed)
            try? store.save(s)
            var cursor = start
            for (kind, m) in minutes {
                let e = cursor.addingTimeInterval(Double(m * 60))
                try? store.save(Segment(sessionID: s.id, kind: kind, start: cursor, end: e))
                if kind == .pause { try? store.save(Interruption(sessionID: s.id, at: cursor, kind: .external, reason: "Phone")) }
                cursor = e
            }
        }
        block(macro, t(9, 0), [(.work, 30), (.pause, 2), (.work, 20), (.breakTime, 10)], outcome: .completed, focus: 4,
              intention: "Tutorial 6 problem set drafted", preset: .fiftyTen)
        block(slythos, t(10, 5), [(.work, 25), (.breakTime, 5)], outcome: .completed, focus: 3,
              intention: "Landing page copy", preset: .pomodoro)
        block(admin, t(11, 0), [(.work, 12)], outcome: .endedEarly, focus: 2, intention: "Inbox zero", preset: .pomodoro)
        _ = try? store.addManualBlock(tagID: study, start: t(13, 0), end: t(14, 0), intention: "Lecture")
        try? store.save(Interruption(sessionID: nil, at: t(11, 5), kind: .selfInitiated, reason: "Twitter"))
        try? store.save(Note(at: t(9, 40), body: "Elasticity question 3 needs the graph", sessionID: nil, dayKey: clock.dayKey(for: now)))
        try? store.save(Note(at: now, body: "Email tutor about extension", sessionID: nil, dayKey: clock.dayKey(for: now), parked: true))

        // Five weeks of history, so patterns, the heatmap and trends have something to show.
        var rng = SeededRandom(seed: 7)
        for back in 1...35 {
            let d = clock.addingDays(-back, to: day)
            let weekday = clock.calendar.component(.weekday, from: d)
            guard weekday != 1 || back % 2 == 0 else { continue }
            func at(_ h: Int, _ m: Int) -> Date { clock.instant(on: d, minutes: h * 60 + m) }
            let plan: [(UUID, Int, Int, Int)] = [(macro, 9, 0, 50), (slythos, 10, 15, 25), (study, 14, 0, 50), (admin, 16, 30, 25), (slythos, 20, 0, 25)]
            for (tag, h, m, minutes) in plan where rng.next() < 0.75 {
                let completed = rng.next() < (h < 12 ? 0.85 : 0.6)
                let worked = completed ? minutes : Int(Double(minutes) * (0.3 + 0.5 * rng.next()))
                let focus = max(1, min(5, (h < 12 ? 4 : 3) + Int((rng.next() * 3).rounded()) - 1))
                let preset: Preset = minutes == 50 ? .fiftyTen : .pomodoro
                var segs: [(SegmentKind, Int)] = [(.work, worked)]
                if rng.next() < 0.3 { segs = [(.work, worked / 2), (.pause, 3), (.work, worked - worked / 2)] }
                if completed { segs.append((.breakTime, preset.shortBreakMinutes)) }
                block(tag, at(h, m), segs, outcome: completed ? .completed : .endedEarly, focus: focus,
                      intention: ["Problem set", "Read chapter", "Landing page", "Inbox", "Outline essay"][Int(rng.next() * 5)], preset: preset)
                if rng.next() < 0.3 {
                    try? store.save(Interruption(sessionID: nil, at: at(h, m + 10), kind: rng.next() < 0.6 ? .selfInitiated : .external,
                                                 reason: ["phone", "slack", "email", "hungry"][Int(rng.next() * 4)]))
                }
            }
            if back <= 20, rng.next() < 0.7 {
                var e = JournalEntry(dayKey: clock.dayKey(for: clock.interval(forDay: d).start))
                e.wins = ["Finished the problem set", "Shipped the landing page", "Good #study morning"][Int(rng.next() * 3)]
                e.blockers = ["Slack pings all afternoon", "Too tired after lectures", "Slack again, and email"][Int(rng.next() * 3)]
                e.mood = 2 + Int(rng.next() * 3)
                e.energy = 2 + Int(rng.next() * 3)
                try? store.save(e)
            }
        }

        // Goals, tasks, plans and today's journal.
        let todayKey = clock.dayKey(for: now)
        try? store.save(Goal(title: "12h a week on Macroeconomics", tagIDs: [macro], target: 12, minimum: 8, stretch: 15, period: .week,
                             ifThenPlan: "If it's a weekday at 9am, I start a 50-minute Macro block at my desk",
                             obstacle: "feeling flat after lectures", obstaclePlan: "do 25 minutes instead of 50",
                             reminder: GoalReminder(weekdays: [2, 3, 4, 5, 6], minutes: 9 * 60), sortOrder: 0))
        try? store.save(Goal(direction: .ceiling, title: "Under 1h of Admin a day", tagIDs: [admin], target: 1, period: .day, sortOrder: 1))
        try? store.save(Goal(kind: .journal, title: "Journal 5 of 7 days", target: 5, period: .week, sortOrder: 2))
        try? store.save(Goal(kind: .milestone, title: "Macro assignment", start: clock.addingDays(-10, to: day), due: clock.addingDays(10, to: day),
                             milestones: [Milestone(title: "Drafted", due: clock.addingDays(-3, to: day), doneAt: clock.addingDays(-4, to: day)),
                                          Milestone(title: "Reviewed", due: clock.addingDays(3, to: day)),
                                          Milestone(title: "Submitted", due: clock.addingDays(10, to: day))], sortOrder: 3))
        for (i, (title, tag, est)) in [("Chapter 7 summary", macro, 2), ("Landing page hero copy", slythos, 1),
                                        ("Reply to tutor", admin, 1), ("Problem set 6, Q4–6", macro, 3)].enumerated() {
            try? store.save(TaskItem(title: title, tagID: tag, dayKey: todayKey, estimatePomodoros: est, doneAt: i == 3 ? now : nil, sortOrder: i))
        }
        try? store.save(TaskItem(title: "Read the Krugman paper", tagID: study))
        if let first = store.checklist(dayKey: todayKey).first?.task {
            _ = try? store.addTask("Skim 7.1–7.3", dayKey: todayKey, parentID: first.id)
            if let sub = try? store.addTask("Write the summary", dayKey: todayKey, parentID: first.id) { try? store.setDone(sub.id, true) }
            var linked = first
            linked.goalID = store.goals().first?.id
            try? store.save(linked)
        }
        _ = try? store.addTask("Email Prof. Lee about the extension", dayKey: clock.dayKey(for: clock.interval(forDay: clock.addingDays(-2, to: day)).start))
        try? store.save(PlannedBlock(dayKey: todayKey, start: t(9, 0), end: t(10, 0), tagID: macro, intention: "Problem set"))
        try? store.save(PlannedBlock(dayKey: todayKey, start: t(13, 0), end: t(14, 30), tagID: study, intention: "Lecture"))
        try? store.save(PlannedBlock(dayKey: todayKey, start: t(15, 0), end: t(16, 0), tagID: slythos, intention: "Landing page"))
        var entry = JournalEntry(dayKey: todayKey)
        entry.morningIntention = "Get the assignment draft reviewed"
        entry.wins = "Cracked the elasticity question"
        entry.blockers = "Slack pings after lunch"
        entry.energy = 4
        entry.mood = 4
        entry.tomorrowTop3 = ["Chapter 8 summary", "Tutor email", ""]
        entry.firstBlock = PlannedFirstBlock(tagID: macro, intention: "Chapter 8 summary", startMinutes: 9 * 60)
        entry.body = "Good #study day. See [[\(clock.dayKey(for: clock.interval(forDay: clock.addingDays(-1, to: day)).start))]] for yesterday's plan."
        try? store.save(entry)
        try? store.save(Experiment(name: "Pomodoro vs 50/10", armA: .init(label: "Pomodoro", presetName: "Pomodoro"),
                                   armB: .init(label: "50/10", presetName: "50/10"), start: clock.addingDays(-20, to: day), daysPerArm: 14))
        try? store.mark(pattern: "com.apple.Preview", tagID: study, onTask: true)

        // Running: a Pomodoro on Macro started 14 minutes ago.
        let engine = TimerEngine(store: store, clock: { now.addingTimeInterval(-14 * 60) })
        try? engine.start(preset: .pomodoro, tagID: macro, intention: "Read chapter 7 and summarise", secondaryTagIDs: [slythos])
    }
}
/// `Ascension --ocean-bench`: animates the sea in an 800×670 window for 10 s and prints CPU time used.
enum OceanBench {
    static func run() {
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 800, height: 670), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: OceanBackground(density: .full, animated: true))
        window.makeKeyAndOrderFront(nil)
        func cpu() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        let start = cpu()
        RunLoop.main.run(until: Date().addingTimeInterval(10))
        print(String(format: "ocean bench: %.1f%% CPU (key window)", (cpu() - start) / 10 * 100))
    }
}

/// `Ascension --app-icon <file.png>`: draws the 1024×1024 app icon (scripts/make-icon.sh turns it into AppIcon.icns).
enum AppIconArt {
    static func run(to url: URL) {
        // ImageRenderer keeps the transparent corners outside the rounded square.
        let renderer = ImageRenderer(content: Canvas { ctx, size in draw(&ctx, size: size) }.frame(width: 1024, height: 1024))
        renderer.scale = 1
        renderer.isOpaque = false
        guard let cg = renderer.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("Icon written to \(url.path)")
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        // macOS icon grid: an 824-point rounded square centred on a 1024 canvas.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = Path(roundedRect: tile, cornerRadius: 185, style: .continuous)
        var shadow = ctx
        shadow.addFilter(.shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10))
        shadow.fill(shape, with: .color(Ocean.abyss))
        ctx.clip(to: shape)
        ctx.fill(shape, with: .linearGradient(Gradient(colors: [Color(hex: "#2449A8"), Ocean.deep, Ocean.abyss]),
                                              startPoint: CGPoint(x: 512, y: 100), endPoint: CGPoint(x: 512, y: 924)))
        // Glow and light rays from above.
        ctx.fill(Path(ellipseIn: CGRect(x: 262, y: 120, width: 500, height: 500)),
                 with: .radialGradient(Gradient(colors: [Ocean.glow.opacity(0.55), .clear]), center: CGPoint(x: 512, y: 330),
                                       startRadius: 0, endRadius: 260))
        for (x, w) in [(330.0, 50.0), (520.0, 70.0), (690.0, 44.0)] {
            var ray = Path()
            ray.move(to: CGPoint(x: x - w / 2, y: 100)); ray.addLine(to: CGPoint(x: x + w / 2, y: 100))
            ray.addLine(to: CGPoint(x: x + w * 2.2 + 60, y: 760)); ray.addLine(to: CGPoint(x: x + 60, y: 760)); ray.closeSubpath()
            ctx.fill(ray, with: .linearGradient(Gradient(colors: [Ocean.foam.opacity(0.18), .clear]),
                                                startPoint: CGPoint(x: x, y: 100), endPoint: CGPoint(x: x, y: 760)))
        }
        // The glowing orb the mountain rises toward.
        ctx.fill(Path(ellipseIn: CGRect(x: 452, y: 250, width: 120, height: 120)),
                 with: .radialGradient(Gradient(colors: [Ocean.foam, Ocean.glow, Ocean.glow.opacity(0)]),
                                       center: CGPoint(x: 512, y: 310), startRadius: 0, endRadius: 64))
        // Two peaks: the back one darker, the front one in cyan-mint with a snow cap.
        var back = Path()
        back.move(to: CGPoint(x: 160, y: 760)); back.addLine(to: CGPoint(x: 370, y: 470))
        back.addLine(to: CGPoint(x: 470, y: 590)); back.addLine(to: CGPoint(x: 560, y: 760)); back.closeSubpath()
        ctx.fill(back, with: .linearGradient(Gradient(colors: [Color(hex: "#3A6FB0"), Ocean.deep]),
                                             startPoint: CGPoint(x: 370, y: 470), endPoint: CGPoint(x: 370, y: 760)))
        var front = Path()
        front.move(to: CGPoint(x: 300, y: 760)); front.addLine(to: CGPoint(x: 560, y: 400))
        front.addLine(to: CGPoint(x: 870, y: 760)); front.closeSubpath()
        ctx.fill(front, with: .linearGradient(Gradient(colors: [Ocean.mint, Ocean.glow, Color(hex: "#1B6FA8")]),
                                              startPoint: CGPoint(x: 560, y: 400), endPoint: CGPoint(x: 560, y: 760)))
        var cap = Path()
        cap.move(to: CGPoint(x: 560, y: 400)); cap.addLine(to: CGPoint(x: 616, y: 478))
        cap.addLine(to: CGPoint(x: 588, y: 468)); cap.addLine(to: CGPoint(x: 566, y: 490))
        cap.addLine(to: CGPoint(x: 540, y: 466)); cap.addLine(to: CGPoint(x: 508, y: 472)); cap.closeSubpath()
        ctx.fill(cap, with: .color(Ocean.foam))
        // Deep water at the base, with a wave line.
        var water = Path()
        water.move(to: CGPoint(x: 100, y: 735))
        for i in 0...8 {
            let x = 100 + Double(i) * 103
            water.addQuadCurve(to: CGPoint(x: x + 103, y: 735), control: CGPoint(x: x + 51, y: i % 2 == 0 ? 712 : 758))
        }
        water.addLine(to: CGPoint(x: 924, y: 924)); water.addLine(to: CGPoint(x: 100, y: 924)); water.closeSubpath()
        ctx.fill(water, with: .linearGradient(Gradient(colors: [Ocean.glow.opacity(0.55), Ocean.abyss]),
                                              startPoint: CGPoint(x: 512, y: 720), endPoint: CGPoint(x: 512, y: 924)))
        // A small fish in the water.
        var fish = Path()
        fish.move(to: CGPoint(x: 700, y: 830))
        fish.addQuadCurve(to: CGPoint(x: 620, y: 830), control: CGPoint(x: 660, y: 800))
        fish.addQuadCurve(to: CGPoint(x: 700, y: 830), control: CGPoint(x: 660, y: 860))
        fish.move(to: CGPoint(x: 628, y: 830)); fish.addLine(to: CGPoint(x: 598, y: 812)); fish.addLine(to: CGPoint(x: 598, y: 848)); fish.closeSubpath()
        ctx.fill(fish, with: .color(Ocean.mint.opacity(0.75)))
    }
}

/// `Ascension --mini-timer-test <dir>`: switches the mini-timer on, starts and pauses a block, and saves what it shows.
enum MiniTimerTest {
    static func run(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mini-\(UUID()).sqlite")
        let model = AppModel(databaseURL: url)
        model.wireEngineEvents()
        func snap(_ name: String) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            guard let view = model.miniTimer.panel?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { print("FAIL no panel for", name); return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what) }
        model.updateSettings { $0.miniTimer = true }
        let p = model.miniTimer.panel
        check(p?.isVisible == true, "shows when switched on (idle)")
        check(p.map { $0.level == .statusBar && $0.collectionBehavior.contains(.fullScreenAuxiliary) } == true, "floats over full-screen apps")
        check(p?.isMovableByWindowBackground == true, "draggable")
        snap("mini-idle")
        model.startRun(focusMinutes: 25, breakMinutes: 5, rounds: 2, flow: false)
        snap("mini-running")
        model.togglePause()
        check(model.engine.active?.isPaused == true, "pause works")
        snap("mini-paused")
        model.togglePause()
        // Drag it 300 pt left and 200 pt down with synthetic mouse events, as a real drag would send.
        if let p = model.miniTimer.panel {
            let before = p.frame.origin
            let grabScreen = NSPoint(x: p.frame.minX + 60, y: p.frame.midY)   // on the time text, not a button
            func send(_ type: NSEvent.EventType, _ screen: NSPoint) {
                let local = NSPoint(x: screen.x - p.frame.minX, y: screen.y - p.frame.minY)
                if let e = NSEvent.mouseEvent(with: type, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    p.sendEvent(e)
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            send(.leftMouseDown, grabScreen)
            for i in 1...20 {
                send(.leftMouseDragged, NSPoint(x: grabScreen.x - Double(i) * 15, y: grabScreen.y - Double(i) * 10))
            }
            send(.leftMouseUp, NSPoint(x: grabScreen.x - 300, y: grabScreen.y - 200))
            let moved = NSPoint(x: p.frame.minX - before.x, y: p.frame.minY - before.y)
            check(abs(moved.x + 300) < 20 && abs(moved.y + 200) < 20, "drags with the mouse (moved \(Int(moved.x)), \(Int(moved.y)))")
            check(model.engine.active?.isPaused == false, "dragging didn't press a button")
            snap("mini-moved")
            // On the pause button: a click pauses; a drag from the same spot only moves.
            let onButton = NSPoint(x: p.frame.minX + 124, y: p.frame.midY)
            send(.leftMouseDown, onButton); send(.leftMouseUp, onButton)
            let clickPaused = model.engine.active?.isPaused == true
            check(clickPaused, "a click on the pause button pauses")
            if clickPaused { model.togglePause() }
            let start = p.frame.origin
            let from = NSPoint(x: p.frame.minX + 124, y: p.frame.midY)
            send(.leftMouseDown, from)
            for i in 1...10 { send(.leftMouseDragged, NSPoint(x: from.x + Double(i) * 10, y: from.y)) }
            send(.leftMouseUp, NSPoint(x: from.x + 100, y: from.y))
            check(model.engine.active?.isPaused == false && abs(p.frame.minX - start.x - 100) < 10,
                  "a drag that starts on a button moves it without pausing")
        }
        model.updateSettings { $0.miniTimer = false }
        check(model.miniTimer.panel == nil && p?.isVisible == false, "hides when switched off")
        model.stop()
        try? FileManager.default.removeItem(at: url)
    }
}

/// `Ascension --dock-test`: flips "Show in Dock" and checks the app's Dock presence follows.
enum DockTest {
    static func run() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dock-\(UUID()).sqlite")
        let model = AppModel(databaseURL: url)
        model.applyDockPolicy()
        print(NSApp.activationPolicy() == .accessory ? "ok  " : "FAIL", "menu bar only by default")
        model.updateSettings { $0.showInDock = true }
        print(NSApp.activationPolicy() == .regular ? "ok  " : "FAIL", "in the Dock when switched on")
        model.updateSettings { $0.showInDock = false }
        print(NSApp.activationPolicy() == .accessory ? "ok  " : "FAIL", "out of the Dock when switched off")
        // Working hours: a change shows up straight away in the window every view uses.
        model.updateSettings { $0.workingWindowStartMinutes = 6 * 60; $0.workingWindowEndMinutes = 23 * 60 + 30 }
        let w = model.clock.workingWindow(forDay: model.clock.dayDate(for: Date()), settings: model.settings)
        print(abs(w.duration - 17.5 * 3600) < 1 ? "ok  " : "FAIL", "working hours 6:00 am – 11:30 pm applied (\(w.duration / 3600) h)")
        try? FileManager.default.removeItem(at: url)
    }
}

/// `Ascension --rounds-test`: runs 3 rounds of 25/5 on a fake clock and checks each step.
enum RoundsTest {
    final class Clock { var now = Date() }

    static func run() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rounds-\(UUID()).sqlite")
        let clock = Clock()
        let model = AppModel(databaseURL: url, clock: { clock.now })
        model.wireEngineEvents()
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { failures += 1 } }
        func advance(_ minutes: Double) {
            // Tick every 30 s, as the app does every second.
            for _ in 0..<Int(minutes * 2) { clock.now += 30; model.engine.tick() }
        }
        model.startRun(focusMinutes: 25, breakMinutes: 5, rounds: 3, flow: false)
        check(model.engine.active?.phase == .work && model.roundLabel == "Round 1 of 3", "round 1 focusing")
        for round in 1...3 {
            advance(25.5)
            if round == 3 { break }
            check(model.engine.active?.isReflecting == true, "round \(round): break waits for the reflection")
            advance(2)
            check(model.engine.active?.isReflecting == true, "round \(round): still waiting after 2 minutes")
            model.reflectionDone()
            check(model.engine.active?.isOnBreak == true && model.engine.active?.breakPlannedSeconds == 300,
                  "round \(round): 5-minute break starts after the reflection")
            advance(7)
            check(model.engine.active?.isOnBreak == true, "round \(round): break over, but nothing starts on its own")
            model.endBreak()
            check(model.engine.active?.phase == .work && model.roundLabel == "Round \(round + 1) of 3",
                  "round \(round + 1) starts when you press Start")
        }
        check(model.engine.active == nil, "full stop after the last focus (no break)")
        check(model.runPlan == nil, "run finished")
        let sessions = model.store.allSessions()
        check(sessions.count == 3 && sessions.allSatisfy { $0.outcome == .completed }, "3 completed sessions")
        // Stopping mid-run ends everything.
        model.startRun(focusMinutes: 10, breakMinutes: 2, rounds: 4, flow: false)
        advance(3)
        model.stop()
        check(model.engine.active == nil && model.runPlan == nil, "stop ends the whole run")
        model.closePanel()
        try? FileManager.default.removeItem(at: url)
        print(failures == 0 ? "rounds test passed" : "rounds test FAILED (\(failures))")
    }
}

/// Deterministic numbers for demo data.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}
#endif
