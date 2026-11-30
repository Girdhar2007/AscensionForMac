import AppKit
import AscensionCore
import Carbon.HIToolbox
import Observation
import ServiceManagement
import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
    case today = "Today", plan = "Plan", journal = "Journal", goals = "Goals", insights = "Insights"
    case search = "Search", tags = "Tags", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .today: "calendar.day.timeline.left"
        case .plan: "checklist"
        case .journal: "book.closed"
        case .goals: "flag.checkered"
        case .insights: "chart.xyaxis.line"
        case .search: "magnifyingglass"
        case .tags: "tag"
        case .settings: "gearshape"
        }
    }
}

/// What the quick-start panel opens with.
struct StartPrefill {
    var tagID: UUID?
    var intention = ""
    var taskID: UUID?
    var presetName: String?
    var reason: String?
}

/// Root state: owns the store and timer engine, drives ticking, idle and sleep
/// detection, notifications, system services and the floating quick panels.
@Observable
final class AppModel {
    static let shared = AppModel(databaseURL: Store.defaultDirectory.appendingPathComponent("ascension.sqlite"))

    let store: Store
    let engine: TimerEngine
    /// Ticks every second while a timer runs; drives the countdown.
    private(set) var now = Date()
    /// Ticks every 30 seconds; drives the analytics views.
    private(set) var minute = Date()

    /// Main window navigation.
    var section: MainSection = .today
    var journalDay: Date?
    /// Day shown on the Today screen (nil = today).
    var todayDay: Date?
    var ritualRequested = false
    var searchQuery = ""
    /// A run of rounds (focus then break) started from the wheels; nil for a single block.
    var runPlan: RunPlan? {
        didSet { store.setValue(runPlan, forKey: "runPlan") }
    }

    /// What you're working toward right now. It carries into every block until you finish it and move on.
    var currentFocus = "" {
        didSet { store.setValue(currentFocus.nilIfBlank, forKey: "currentFocus") }
    }

    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored let panels = PanelController()
    @ObservationIgnored let calendar = CalendarService()
    @ObservationIgnored let sampler = ActivitySampler()
    @ObservationIgnored let blocker = SoftBlocker()
    let audio = AudioDirector()
    let recordings = RecordingLibrary()
    @ObservationIgnored let journalLock = JournalLock()
    @ObservationIgnored let miniTimer = MiniTimerController()
    @ObservationIgnored let widget = WidgetBridge()
    @ObservationIgnored var openWindowAction: OpenWindowAction?
    @ObservationIgnored private var secondTimer: Timer?
    @ObservationIgnored private var minuteTimer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(databaseURL: URL, clock: @escaping () -> Date = Date.init) {
        do {
            try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            store = try Store(path: databaseURL.path)
            try store.seedTagsIfEmpty()
        } catch {
            fatalError("Ascension could not open its database: \(error)")
        }
        engine = TimerEngine(store: store, clock: clock)
        currentFocus = store.value(String.self, forKey: "currentFocus") ?? ""
        runPlan = store.value(RunPlan.self, forKey: "runPlan")
        if engine.active == nil { runPlan = nil }
    }

    /// Reading `revision` makes every view that uses settings refresh when any setting changes
    /// (e.g. switching the theme from the menu bar also restyles the main window).
    var settings: AppSettings { _ = store.revision; return store.settings }
    var tags: [Tag] { _ = store.revision; return store.tags() }
    var clock: DayClock { DayClock(dayStartHour: settings.dayStartHour) }
    var todayKey: String { clock.dayKey(for: now > minute ? now : minute) }

    func launch() {
        recordings.reload(chosen: settings.recordingsFolder)
        store.rollingBackup(into: Store.defaultDirectory.appendingPathComponent("Backups", isDirectory: true))
        store.pruneSamples(olderThanDays: settings.sampleRetentionDays)
        wireEngineEvents()
        notifier.onResponse = { [weak self] action, request in self?.handleNotification(action: action, request: request) }
        notifier.setUp()
        panels.theme = { [weak self] in self?.settings ?? AppSettings() }
        sampler.store = store
        sampler.sessionProvider = { [weak self] in
            guard let a = self?.engine.active, !a.isOnBreak, !a.isPaused else { return nil }
            return a.sessionID
        }
        blocker.isFocusing = { [weak self] in
            guard let a = self?.engine.active else { return false }
            return !a.isOnBreak && !a.isPaused
        }
        blocker.settings = { [weak self] in self?.settings ?? AppSettings() }
        registerHotKeys()
        observeSystem()
        minuteTimer = repeating(every: 30) { [weak self] in
            guard let self else { return }
            minute = Date()
            widget.update(self)
        }
        store.onChange = { [weak self] in
            MainActor.assumeIsolated { if let self { self.widget.schedule(self) } }
        }
        engineChanged()
        widget.update(self)
        remindersChanged()
        if let gap = engine.pendingIdle { showIdleReturn(gap) } else { checkForLapse() }
    }

    // MARK: Display

    var currentTag: Tag? { tags.tag(engine.session?.primaryTagID) }

    /// "24:15 · Study", "+02:10 · Study", "Break 04:12", or nil when idle.
    var menuBarTitle: String? {
        guard let a = engine.active else { return nil }
        let tag = currentTag.map { " · " + String($0.name.prefix(12)) } ?? ""
        if a.isReflecting { return "✓ Rate your block" }
        if a.isOnBreak {
            let r = engine.breakRemaining(now: now) ?? 0
            return r >= 0 ? "Break " + Fmt.clock(r) : "Break over · start ▶"
        }
        let prefix = a.isPaused ? "❚❚ " : ""
        if let r = engine.workRemaining(now: now) {
            return prefix + (r >= 0 ? Fmt.clock(r) : "+" + Fmt.clock(r)) + tag
        }
        return prefix + Fmt.clock(engine.workSeconds(now: now)) + tag
    }

    var todaySummary: DaySummary {
        _ = store.revision
        let now = engine.isRunning ? self.now : minute
        let day = clock.dayDate(for: now)
        let interval = clock.interval(forDay: day)
        return Metrics.summary(interval: interval, workingWindow: clock.workingWindow(forDay: day, settings: settings),
                               sessions: store.sessions(overlapping: interval), segments: store.segments(overlapping: interval),
                               interruptions: store.interruptions(in: interval), settings: settings, now: now)
    }

    /// Plan for a new session: the planned block happening now, else the first block planned last night.
    func prefill() -> StartPrefill {
        let now = Date()
        let settings = self.settings
        var p = StartPrefill(tagID: settings.lastTagID)
        if let block = store.plannedBlocks(overlapping: DateInterval(start: now.addingTimeInterval(-60), end: now.addingTimeInterval(15 * 60))).first {
            p.tagID = block.tagID ?? p.tagID
            p.intention = block.intention
            p.taskID = block.taskID
            p.reason = "Planned \(Fmt.time(block.start))–\(Fmt.time(block.end))"
        } else if store.sessions(overlapping: clock.interval(forDay: clock.dayDate(for: now))).isEmpty,
                  let first = store.journalEntry(dayKey: clock.dayKey(for: clock.interval(forDay: clock.addingDays(-1, to: clock.dayDate(for: now))).start))?.firstBlock {
            p.tagID = first.tagID ?? p.tagID
            p.intention = first.intention
            p.reason = "Your first block, planned last night"
        }
        if let (e, arm) = store.activeExperiment(now: now) {
            p.presetName = arm == "A" ? e.armA.presetName : e.armB.presetName
            p.reason = [p.reason, "Experiment “\(e.name)”, arm \(arm)"].compactMap { $0 }.joined(separator: " · ")
        }
        return p
    }

    // MARK: Commands

    func start(preset: Preset, tagID: UUID?, intention: String, taskID: UUID? = nil, estimateMinutes: Double? = nil,
               sound: SoundChoice? = nil, secondaryTagIDs: [UUID] = []) {
        var experimentTag: String?
        if let (e, arm) = store.activeExperiment(), (arm == "A" ? e.armA : e.armB).presetName == preset.name {
            experimentTag = e.tag(arm: arm)
        }
        // A block without its own intention works on the current focus; a new intention becomes the focus.
        let intention = intention.nilIfBlank ?? currentFocus.nilIfBlank ?? ""
        if !intention.isEmpty, intention != currentFocus { currentFocus = intention }
        attempt {
            try engine.start(preset: preset, tagID: tagID, intention: intention,
                             secondaryTagIDs: secondaryTagIDs.filter { $0 != tagID }, taskID: taskID,
                             estimateMinutes: estimateMinutes, experiment: experimentTag)
        }
        Automations.sessionStarted(settings)
        if let id = engine.session?.id {
            store.setValue(SessionSound(sessionID: id, choice: (sound ?? defaultFocusSound).raw), forKey: SessionSound.key)
            if audio.role == .focus || audio.role == .rest { audio.stop(fade: false) }
        }
        syncAudio()
    }

    /// One tap: last tag, given preset, no intention.
    func quickStart(_ preset: Preset) {
        let ids = nextTagIDs
        start(preset: preset, tagID: ids.first, intention: "", secondaryTagIDs: Array(ids.dropFirst()))
    }

    /// Starts a block on a task (top-3 buttons).
    func start(task: TaskItem) {
        let preset = settings.preset(named: settings.lastPresetName)
        start(preset: preset, tagID: task.tagID ?? settings.lastTagID, intention: task.title, taskID: task.id,
              estimateMinutes: task.estimatePomodoros.map { Double($0) * Planning.pomodoroMinutes })
    }

    /// True while a work interval (not a break) is running.
    var isWorking: Bool { engine.active?.isWorkPhase ?? false }

    /// Tags the next block will use: the main one first.
    var nextTagIDs: [UUID] {
        let s = settings
        var ids: [UUID] = s.lastTagID.map { [$0] } ?? []
        for t in s.lastSecondaryTagIDs where !ids.contains(t) { ids.append(t) }
        let existing = Set(tags.map(\.id))
        return ids.filter(existing.contains)
    }

    /// The running block's tags, or the ones the next block will use.
    var selectedTagIDs: [UUID] { isWorking ? (engine.session?.allTagIDs ?? []) : nextTagIDs }

    /// Sets the running block's tags (first = main), and makes them the default for the next block.
    func setTags(_ ids: [UUID]) {
        if isWorking, var s = engine.session {
            s.primaryTagID = ids.first
            s.secondaryTagIDs = Array(ids.dropFirst())
            attempt {
                try store.save(s)
                engine.refresh()
            }
        }
        updateSettings {
            $0.lastTagID = ids.first
            $0.lastSecondaryTagIDs = Array(ids.dropFirst())
        }
    }

    /// Adds or removes one tag; nil clears them all.
    func toggleTag(_ id: UUID?) {
        guard let id else { setTags([]); return }
        var ids = selectedTagIDs
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
        setTags(ids)
    }

    func togglePause() { attempt { try engine.togglePause() } }
    func pause(kind: InterruptionKind, reason: String?) { attempt { try engine.pause(kind: kind, reason: reason) } }
    func extend() { attempt { try engine.extend(minutes: 5) } }
    /// Ends the block. If a reflection will be asked for, the break waits until it's submitted.
    func takeBreak() {
        let willReflect = engine.session.map { $0.source == .timer && $0.focus == nil } ?? false
        attempt { try engine.finishWork(takeBreak: true, deferBreak: willReflect) }
    }

    /// The reflection was submitted (or skipped): now the break starts.
    func reflectionDone() {
        if engine.active?.isReflecting == true { attempt { try engine.startPendingBreak() } }
    }
    /// Ends the block (or break) and the whole run.
    func stop() {
        runPlan = nil
        attempt { try engine.stop(reason: nil) }
    }
    func abandon(reason: String?) {
        attempt { try engine.abandon(reason: reason) }
        Automations.sessionEnded(settings)
    }
    func extendBreak() { engine.extendBreak(minutes: 5); engineChanged() }
    /// Ends the break; in a run, this is the "start the next round" button.
    func endBreak() {
        attempt { try engine.endBreak() }
        if runPlan != nil { startNextRound() }
    }

    /// Ends the break without starting anything.
    func endBreakOnly() {
        runPlan = nil
        attempt { try engine.endBreak() }
    }

    // MARK: Rounds

    private func stopAfterLastRound() {
        attempt { try engine.finishWork(takeBreak: false) }
    }

    /// Starts a run straight from the wheels: `rounds` blocks of focus, each followed by a break,
    /// stopping after the last focus. Flow counts up; its breaks are sized to the work.
    func startRun(focusMinutes: Int, breakMinutes: Int, rounds: Int, flow: Bool, tagIDs: [UUID]? = nil,
                  intention: String = "", taskID: UUID? = nil, estimateMinutes: Double? = nil, sound: SoundChoice? = nil,
                  preset override: Preset? = nil) {
        let preset = override ?? (flow ? Preset.flowtime : Preset.custom(minutes: focusMinutes, breakMinutes: breakMinutes))
        runPlan = RunPlan(presetName: preset.name, rounds: max(1, rounds), completed: 0)
        let ids = tagIDs ?? nextTagIDs
        start(preset: preset, tagID: ids.first, intention: intention, taskID: taskID,
              estimateMinutes: estimateMinutes, sound: sound, secondaryTagIDs: Array(ids.dropFirst()))
    }

    private func startNextRound() {
        guard let plan = runPlan, engine.active == nil else { return }
        let last = store.allSessions().last
        let ids = last?.allTagIDs ?? nextTagIDs
        start(preset: settings.preset(named: plan.presetName), tagID: ids.first, intention: currentFocus,
              secondaryTagIDs: Array(ids.dropFirst()))
    }

    /// Round N of M for the running block, if it's part of a run.
    var roundLabel: String? {
        guard let p = runPlan, p.rounds > 1 else { return nil }
        let isBreak = engine.active?.isOnBreak == true
        return "Round \(min(p.rounds, p.completed + (isBreak ? 0 : 1))) of \(p.rounds)"
    }

    /// The pause already logged an interruption; this records who caused it.
    func retagLastPause(_ kind: InterruptionKind) {
        guard let a = engine.active, let pausedAt = a.pausedAt else { return }
        attempt {
            if var i = store.interruptions(session: a.sessionID).last(where: { abs($0.at.timeIntervalSince(pausedAt)) < 1 }) {
                i.kind = kind
                try store.save(i)
            }
        }
    }

    func logInterruption(kind: InterruptionKind, reason: String?) {
        attempt {
            try store.save(Interruption(sessionID: engine.active?.isOnBreak == false ? engine.session?.id : nil,
                                        at: Date(), kind: kind, reason: reason?.nilIfBlank))
        }
    }

    func addNote(_ body: String, parked: Bool) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let at = Date()
        attempt {
            try store.save(Note(at: at, body: text, sessionID: engine.active?.isOnBreak == false ? engine.session?.id : nil,
                                dayKey: clock.dayKey(for: at), parked: parked))
        }
    }

    func saveReflection(_ session: Session) {
        attempt { try store.save(session) }
        // "Done" on the focus you've been carrying means you're moving on.
        if session.intentionDone == true, session.intention == currentFocus { currentFocus = "" }
        reflectionDone()
    }

    /// Marks the current focus finished (and its latest block's intention done) so the next block starts fresh.
    func finishFocus() {
        let focus = currentFocus
        guard !focus.isEmpty else { return }
        if var last = store.allSessions().last(where: { $0.intention == focus && $0.outcome != .running }),
           last.intentionDone != true {
            last.intentionDone = true
            attempt { try store.save(last) }
        }
        currentFocus = ""
    }

    func resolveIdle(_ decision: IdleDecision) {
        attempt { try engine.resolveIdle(decision) }
        panels.close()
    }

    func attempt(_ body: () throws -> Void) {
        do { try body() } catch { NSAlert(error: error).runModal() }
        engineChanged()
    }

    /// Re-plans timers, notifications and services after anything changes.
    private func engineChanged() {
        now = Date()
        if engine.isRunning, secondTimer == nil {
            secondTimer = repeating(every: 1) { [weak self] in self?.tick() }
        } else if !engine.isRunning {
            secondTimer?.invalidate()
            secondTimer = nil
        }
        let settings = self.settings
        notifier.sync(engine: engine, settings: settings, tagName: currentTag?.name)
        sampler.update(enabled: settings.activitySampling)
        blocker.update()
        miniTimer.update(visible: settings.miniTimer, model: self)
        syncAudio()
        widget.schedule(self, after: 0.3)
    }

    private var tickCount = 0

    private func tick() {
        now = Date()
        engine.tick()
        tickCount += 1
        if tickCount % 5 == 0 { checkIdle() }
        if !engine.isRunning { engineChanged() }
    }

    private func checkIdle() {
        guard settings.idleDetection, let a = engine.active, a.isWorkPhase, !a.isPaused else { return }
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        try? engine.observeIdle(secondsSinceInput: idle, threshold: Double(settings.idleMinutes * 60))
    }

    // MARK: Events

    func wireEngineEvents() { engine.onEvent = { [weak self] in self?.handle($0) } }

    private func handle(_ event: TimerEvent) {
        switch event {
        case .workIntervalEnded:
            // In a run, time's up moves straight on: a break, or a full stop after the last round.
            if let plan = runPlan {
                if plan.completed + 1 >= plan.rounds { stopAfterLastRound() } else { takeBreak() }
            }
        case .breakEnded:
            // The "Break's over" notification asks you to start; nothing starts on its own.
            break
        case .longPause:
            break
        case .sessionFinished(let id):
            if var plan = runPlan {
                plan.completed += 1
                if plan.completed >= plan.rounds {
                    runPlan = nil
                    // Finished the last round by taking a break by hand: stop there.
                    if engine.active.map({ $0.isOnBreak || $0.isReflecting }) == true { attempt { try engine.endBreak() } }
                } else {
                    runPlan = plan
                }
            }
            if let s = store.session(id) {
                writeBackToCalendar(s)
                Automations.sessionEnded(settings)
                if s.needsReflection { showReflection(s) } else { reflectionDone() }
            }
        case .idleReturned(let gap):
            showIdleReturn(gap)
        }
        engineChanged()
    }

    private func handleNotification(action: String, request: String) {
        switch Notifier.Action(rawValue: action) {
        case .startBreak: takeBreak()
        case .extend: extend()
        case .end: stop()
        case .startNext: if runPlan != nil { endBreak() } else { endBreakOnly(); showQuickStart() }
        case .extendBreak: extendBreak()
        case .resume: togglePause()
        case .startGoal:
            showQuickStart(goalID: Notifier.goalID(from: request))
        case .openJournal, nil:
            if request.hasPrefix(Notifier.ID.shutdown) { openShutdownRitual() }
            else if request.hasPrefix(Notifier.ID.morning) { openMain(.journal) }
            else if request.hasPrefix(Notifier.ID.goal) { showQuickStart(goalID: Notifier.goalID(from: request)) }
        }
    }

    private func writeBackToCalendar(_ s: Session) {
        guard let id = settings.calendarWriteBackID, s.outcome == .completed || s.outcome == .endedEarly else { return }
        let path = tags.path(s.primaryTagID)
        let minutes = store.segments(session: s.id).filter { $0.kind.isWork }.reduce(0) { $0 + $1.duration(now: Date()) } / 60
        let title = [path.isEmpty ? "Focus" : path, s.intention.nilIfBlank].compactMap { $0 }.joined(separator: " · ")
        calendar.writeBack(session: s, title: title, workMinutes: minutes, calendarID: id)
    }

    /// Goals' if-then cues, the shutdown ritual and the morning intention.
    func remindersChanged() {
        notifier.syncReminders(goals: store.goals(), settings: settings)
    }

    // MARK: Lapses

    /// Coming back after 3+ days opens a short, no-shame re-plan.
    private func checkForLapse() {
        guard let days = store.daysSinceLastSession(), days >= 3 else { return }
        let key = "lapsePrompt-\(clock.dayKey(for: Date()))"
        guard store.value(Bool.self, forKey: key) == nil else { return }
        store.setValue(true, forKey: key)
        panels.show(WelcomeBackView(model: self, days: days))
    }

    // MARK: Panels & windows

    func showQuickStart(goalID: UUID? = nil) {
        var p = prefill()
        if let goalID, let goal = store.goal(goalID) {
            p.tagID = goal.tagIDs.first ?? p.tagID
            p.reason = "If-then plan: \(goal.ifThenPlan.nilIfBlank ?? goal.title)"
        }
        panels.show(QuickStartView(model: self, prefill: p))
    }
    func showNote(parked: Bool = false) { panels.show(NoteEntryView(model: self, parked: parked)) }
    func showInterruption() { panels.show(InterruptionEntryView(model: self)) }
    func showReflection(_ session: Session) { panels.show(ReflectionView(model: self, session: session)) }
    func showIdleReturn(_ gap: IdleGap) { panels.show(IdleReturnView(model: self, gap: gap)) }
    func showAbandon() { panels.show(AbandonView(model: self)) }
    func closePanel() { panels.close() }

    func openMain(_ section: MainSection? = nil) {
        if let section { self.section = section }
        openWindowAction?(id: "main")
        NSApp.activate()
    }

    func openShutdownRitual() {
        journalDay = nil
        ritualRequested = true
        openMain(.journal)
    }

    // MARK: Sound

    /// What a new block plays unless the start panel says otherwise.
    var defaultFocusSound: SoundChoice {
        let choice = SoundChoice(settings.focusSound)
        if choice == .none, let legacy = settings.soundscape { return .soundscape(legacy) }
        return choice
    }

    /// The sound picked for the running session.
    private struct SessionSound: Codable {
        static let key = "sessionSound"
        var sessionID: UUID
        var choice: String?
    }

    /// Which session or break the automatic audio was last started for, so it starts once and
    /// doesn't override anything you play by hand.
    @ObservationIgnored private var autoAudioFor: String?
    /// Set when you pause the sound yourself, so the timer doesn't resume it behind your back.
    @ObservationIgnored private var audioPausedByUser = false

    /// Keeps automatic audio in step with the timer: plays during work, pauses with it, fades at the end,
    /// and plays the break sound during breaks.
    private func syncAudio() {
        let s = settings
        guard let a = engine.active, let session = engine.session else {
            if audio.role == .focus || audio.role == .rest { audio.stop(fade: true) }
            autoAudioFor = nil
            return
        }
        if a.isReflecting {
            if audio.role == .focus || audio.role == .rest { audio.stop(fade: true) }
            return
        }
        if a.isOnBreak {
            let key = "break-\(session.id)"
            if audio.role == .focus { audio.stop(fade: true) }
            guard autoAudioFor != key, audio.role != .manual else { return }
            autoAudioFor = key
            let minutes = a.breakPlannedSeconds.map { Int(($0 / 60).rounded()) }
            play(SoundChoice(s.breakSound), role: .rest, blockMinutes: minutes, startAt: 0)
            return
        }
        if audio.role == .rest { audio.stop(fade: true) }
        let key = "work-\(session.id)"
        if autoAudioFor != key, audio.role != .manual {
            autoAudioFor = key
            audioPausedByUser = false
            let saved = store.value(SessionSound.self, forKey: SessionSound.key)
            let choice = saved?.sessionID == session.id ? SoundChoice(saved?.choice) : defaultFocusSound
            let minutes = session.plannedWorkSeconds.map { Int(($0 / 60).rounded()) }
            // After a relaunch, pick the recording up where the block is.
            play(choice, role: .focus, blockMinutes: minutes, startAt: engine.workSeconds())
        }
        if audio.role == .focus {
            if a.isPaused { audio.pause() } else if !audioPausedByUser { audio.resume(volume: volume(for: audio)) }
        }
    }

    private func volume(for audio: AudioDirector) -> Double {
        audio.duration == nil ? settings.soundscapeVolume : settings.recordingVolume
    }

    /// Plays a choice; folders resolve to the track that best fits the block.
    func play(_ choice: SoundChoice, role: AudioDirector.Role, blockMinutes: Int?, startAt: TimeInterval = 0) {
        let s = settings
        switch choice {
        case .none:
            if role == .manual { audio.stop(fade: true) }
        case .soundscape(let name):
            if let kind = Soundscape.Kind(rawValue: name) { audio.play(soundscape: kind, volume: s.soundscapeVolume, role: role) }
        case .recording, .folder:
            guard let track = SoundMatching.resolve(choice, tracks: recordings.tracks, blockMinutes: blockMinutes),
                  let url = recordings.url(for: track) else { return }
            audio.play(track: url, title: track.title, loop: s.loopRecordings, volume: s.recordingVolume, role: role,
                       startAt: startAt)
        }
    }

    /// Plays something by hand from the menu bar; automatic audio leaves it alone until you stop it.
    func playManually(_ choice: SoundChoice) {
        play(choice, role: .manual, blockMinutes: engine.session?.plannedWorkSeconds.map { Int($0 / 60) })
    }

    func stopAudio() { audio.stop(fade: true) }

    func toggleAudioPause() {
        if audio.isPaused { audio.resume(volume: volume(for: audio)) } else { audio.pause() }
        audioPausedByUser = audio.isPaused
    }

    // MARK: System

    private func registerHotKeys() {
        HotKeys.shared.register(kVK_ANSI_S, id: 1) { [weak self] in
            guard let self else { return }
            if let a = engine.active, !a.isOnBreak { togglePause() } else { showQuickStart() }
        }
        HotKeys.shared.register(kVK_ANSI_N, id: 2) { [weak self] in self?.showNote() }
        HotKeys.shared.register(kVK_ANSI_I, id: 3) { [weak self] in self?.showInterruption() }
    }

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        let away: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                self?.attempt { try self?.engine.systemWillSleep() }
                self?.journalLock.lock()
            }
        }
        let back: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        observers += [
            ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: away),
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: away),
            ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: back),
            DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil,
                                                                queue: .main, using: away),
            DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil,
                                                                queue: .main, using: back),
            NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: back),
            NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main, using: back),
        ]
    }

    private func repeating(every seconds: TimeInterval, _ body: @escaping @MainActor @Sendable () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated { body() } }
        timer.tolerance = seconds * 0.1
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: Settings helpers

    func updateSettings(_ change: (inout AppSettings) -> Void) {
        var s = store.settings
        let dockBefore = s.showInDock
        change(&s)
        store.settings = s
        engineChanged()
        remindersChanged()
        if s.showInDock != dockBefore { applyDockPolicy() }
    }

    /// A Dock icon and ⌘-Tab entry when "Show in Dock" is on; menu bar only otherwise.
    func applyDockPolicy() {
        let wanted: NSApplication.ActivationPolicy = settings.showInDock ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        let hadWindow = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
        NSApp.setActivationPolicy(wanted)
        // Switching policy can send the app to the back; keep the open window in front.
        if hadWindow { DispatchQueue.main.async { NSApp.activate() } }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                // macOS sometimes needs you to approve it in Login Items first.
                if SMAppService.mainApp.status != .requiresApproval { NSAlert(error: error).runModal() }
            }
            if newValue, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            minute = Date() // SMAppService isn't observable; nudge views to re-read the status
        }
    }

    // MARK: Export

    func export(csv: Bool) {
        let panel = NSSavePanel()
        let stamp = clock.dayKey(for: Date())
        panel.nameFieldStringValue = csv ? "ascension-sessions-\(stamp).csv" : "ascension-\(stamp).json"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bundle = store.exportBundle()
            if csv { try bundle.sessionsCSV().write(to: url, atomically: true, encoding: .utf8) }
            else { try bundle.json().write(to: url, options: .atomic) }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Erases every session, note, goal, journal entry and sample (Settings › Your data).
    func deleteEverything() {
        attempt {
            if engine.isRunning { try engine.stop(reason: nil) }
            try store.db.execute("""
                DELETE FROM segment; DELETE FROM interruption; DELETE FROM note; DELETE FROM session;
                DELETE FROM journal_entry; DELETE FROM attachment; DELETE FROM review; DELETE FROM goal_check_in;
                DELETE FROM goal; DELETE FROM task; DELETE FROM planned_block; DELETE FROM activity_sample;
                DELETE FROM on_task_rule; DELETE FROM experiment; DELETE FROM search_index;
                """)
            try? FileManager.default.removeItem(at: Store.attachmentsDirectory)
            store.settings = AppSettings()
        }
        remindersChanged()
    }
}

/// A run of rounds: how many blocks, how many are done, and the focus/break preset.
struct RunPlan: Codable, Equatable {
    var presetName: String
    var rounds: Int
    var completed: Int
}
