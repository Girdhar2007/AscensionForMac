import AscensionCore
import SwiftUI

/// ⌃⌥S and "Start session…": the menu bar's tag chips and minute wheel, plus intention, task and estimate.
/// Return starts, so a session is still two keystrokes away.
struct QuickStartView: View {
    let model: AppModel
    var prefill = StartPrefill()
    /// Picked tags; the first is the main one.
    @State private var tagIDs: [UUID] = []
    @State private var intention = ""
    @State private var minutes = 25
    @State private var breakMinutes = 5
    @State private var rounds = 1
    @State private var flow = false
    /// A saved preset suggested by the prefill (e.g. an experiment arm); used while its length is unchanged.
    @State private var suggestedPreset: Preset?
    @State private var taskID: UUID?
    @State private var estimate = ""
    @State private var suggestions: [TagSuggestion] = []
    @State private var sound: SoundChoice = .none
    @FocusState private var intentionFocused: Bool

    private var preset: Preset {
        if let p = suggestedPreset, p.mode == .flowtime ? flow : (!flow && p.workMinutes == minutes) { return p }
        return flow ? .flowtime : .custom(minutes: minutes)
    }

    var body: some View {
        let recent = model.store.recentIntentions(limit: 5)
        let tasks = model.store.tasks(dayKey: model.todayKey).filter { !$0.isDone }
        let tags = model.tags
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Start a session").font(.headline)
                Spacer()
                if let reason = prefill.reason { Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            RoundWheels(model: model, minutes: $minutes, breakMinutes: $breakMinutes, rounds: $rounds, flow: $flow)
            Text(RoundWheels.summary(minutes: minutes, breakMinutes: breakMinutes, rounds: rounds, flow: flow))
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            Divider()
            TagBar(model: model, selection: $tagIDs)
            let shown = suggestions.filter { !tagIDs.contains($0.tagID) }
            if !shown.isEmpty {
                HStack(spacing: 6) {
                    Text("Suggested:").font(.caption).foregroundStyle(.secondary)
                    ForEach(shown.prefix(3)) { s in
                        Button { tagIDs.append(s.tagID) } label: {
                            TagLabel(tag: tags.tag(s.tagID)).font(.caption)
                        }
                        .buttonStyle(.bordered).controlSize(.small).help(s.reason)
                    }
                }
            }
            Divider()
            HStack {
                Text("Sound").foregroundStyle(.secondary)
                SoundPicker(model: model, choice: $sound, blockMinutes: flow ? nil : minutes)
                Spacer()
            }
            Divider()
            TextField("What will be true at the end of this block?", text: $intention)
                .textFieldStyle(.roundedBorder)
                .focused($intentionFocused)
                .onSubmit(start)
            if !recent.isEmpty, intention.isEmpty {
                FlowRow(items: recent) { s in
                    Button(s) { intention = s }.buttonStyle(.bordered).controlSize(.small).lineLimit(1)
                }
            }
            if !tasks.isEmpty {
                Picker("Task", selection: $taskID) {
                    Text("No task").tag(UUID?.none)
                    ForEach(tasks) { t in Text(t.title).tag(Optional(t.id)) }
                }
                .onChange(of: taskID) { _, id in
                    guard let t = tasks.first(where: { $0.id == id }) else { return }
                    if intention.isEmpty { intention = t.title }
                    if let tag = t.tagID, !tagIDs.contains(tag) { tagIDs.insert(tag, at: 0) }
                    if let p = t.estimatePomodoros { estimate = String(Int(Double(p) * Planning.pomodoroMinutes)) }
                }
            }
            HStack {
                Text("Estimate").foregroundStyle(.secondary)
                TextField("min", text: $estimate).frame(width: 50).textFieldStyle(.roundedBorder)
                Text("min").foregroundStyle(.secondary)
                EstimateHint(model: model, tagID: tagIDs.first)
            }
            HStack {
                                Spacer()
                Button("Cancel", action: model.closePanel).keyboardShortcut(.cancelAction)
                Button("Start session", action: start).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .onAppear {
            let settings = model.settings
            // The prefill's tag (plan or experiment), or whatever was picked last time.
            if let id = prefill.tagID, id != model.nextTagIDs.first, tags.contains(where: { $0.id == id }) {
                tagIDs = [id]
            } else {
                tagIDs = model.nextTagIDs
            }
            intention = prefill.intention.nilIfBlank ?? model.currentFocus
            taskID = prefill.taskID
            minutes = model.store.value(Int.self, forKey: WheelKeys.minutes) ?? 25
            breakMinutes = model.store.value(Int.self, forKey: WheelKeys.breakMinutes) ?? 5
            rounds = model.store.value(Int.self, forKey: WheelKeys.rounds) ?? 1
            flow = model.store.value(Bool.self, forKey: WheelKeys.flow) ?? false
            sound = model.defaultFocusSound
            if let name = prefill.presetName {
                let p = settings.preset(named: name)
                suggestedPreset = p
                flow = p.mode == .flowtime
                if p.mode != .flowtime {
                    minutes = min(90, max(1, p.workMinutes))
                    breakMinutes = min(30, max(1, p.shortBreakMinutes))
                }
            }
            intentionFocused = true
            loadSuggestions()
        }
    }

    private func loadSuggestions() {
        let now = Date()
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let recent = model.store.sessions(overlapping: DateInterval(start: now.addingTimeInterval(-56 * 86400), end: now))
        suggestions = Planning.suggestTags(
            now: now, tags: model.tags, recentSessions: recent,
            eventTitle: model.calendar.currentEventTitle(calendarIDs: model.settings.calendarImportIDs),
            frontAppTagHistory: front.map(model.store.tagHistory(forBundleID:)) ?? [:])
    }

    private func start() {
        model.store.setValue(minutes, forKey: WheelKeys.minutes)
        model.store.setValue(breakMinutes, forKey: WheelKeys.breakMinutes)
        model.store.setValue(rounds, forKey: WheelKeys.rounds)
        model.store.setValue(flow, forKey: WheelKeys.flow)
        // The sound you pick becomes the default for the next block too.
        if sound != model.defaultFocusSound { model.updateSettings { $0.focusSound = sound.raw } }
        // An experiment's preset is kept while its length is unchanged, so the session counts toward the experiment.
        let keep = suggestedPreset.flatMap { p in preset == p ? p : nil }
        model.startRun(focusMinutes: minutes, breakMinutes: breakMinutes, rounds: rounds, flow: flow, tagIDs: tagIDs,
                       intention: intention, taskID: taskID, estimateMinutes: Double(estimate), sound: sound, preset: keep)
        model.closePanel()
    }
}

/// "Similar Study blocks took 1.4× your estimate (median 42 min, n = 9)."
struct EstimateHint: View {
    let model: AppModel
    let tagID: UUID?

    var body: some View {
        let stats = model.store.estimateStats(tagID: tagID)
        if stats.samples >= 3, let r = stats.medianRatio {
            Text(String(format: "Similar work took %.1f× the estimate", r)
                 + (stats.medianActualMinutes.map { String(format: ", median %.0f min", $0) } ?? "") + " (n = \(stats.samples))")
                .font(.caption).foregroundStyle(r > 1.2 ? .orange : .secondary)
        } else {
            Text("Estimates calibrate after 3 finished ones").font(.caption).foregroundStyle(.tertiary)
        }
    }
}

/// After 3+ days away: no streak shaming, just a short re-plan.
struct WelcomeBackView: View {
    let model: AppModel
    let days: Int

    var body: some View {
        let goals = model.store.goals().filter { $0.status == .active }
        VStack(alignment: .leading, spacing: 12) {
            Text("Welcome back").font(.title2.weight(.semibold))
            Text("\(days) days away. Pick one small block to restart.")
                .foregroundStyle(.secondary)
            if !goals.isEmpty {
                Text("Goals").font(.headline)
                ForEach(goals) { g in
                    HStack {
                        Text(g.title)
                        Spacer()
                        Button("Pause for now") {
                            try? model.store.setPaused(g.id, true)
                            model.remindersChanged()
                        }
                        .controlSize(.small)
                    }
                }
            }
            HStack {
                Button("Backfill the gap") { model.closePanel(); model.openMain(.today) }
                Spacer()
                Button("Later", action: model.closePanel).keyboardShortcut(.cancelAction)
                Button("Plan a first block") { model.closePanel(); model.showQuickStart() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// After a block: focus, energy, done? — typed as two digits and a letter.
struct ReflectionView: View {
    let model: AppModel
    @State var session: Session
    @State private var note = ""
    @State private var reason = ""
    @FocusState private var keysFocused: Bool

    private var endedEarly: Bool { session.outcome == .endedEarly }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(endedEarly ? "Ended early — how did it go?" : "Block done — how did it go?").font(.headline)
                Spacer()
                TagLabel(tag: model.tags.tag(session.primaryTagID)).font(.caption)
            }
            if !session.intention.isEmpty {
                Text("“\(session.intention)”").foregroundStyle(.secondary).lineLimit(2)
            }
            RatingPicker(title: "Focus", value: $session.focus)
            RatingPicker(title: "Energy", value: $session.energy)
            if !session.intention.isEmpty {
                Picker("Intention", selection: $session.intentionDone) {
                    Text("Done, move on (Y)").tag(Optional(true))
                    Text("Keep going (N)").tag(Optional(false))
                }
                .pickerStyle(.segmented)
            }
            if endedEarly {
                TextField("Why did it end early? (optional)", text: $reason).textFieldStyle(.roundedBorder)
            }
            TextField("Note (optional)", text: $note).textFieldStyle(.roundedBorder).onSubmit(save)
            HStack {
                Text("1–5 · Y/N · Return").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Skip") {
                    model.closePanel()
                    model.reflectionDone()
                }
                .keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($keysFocused)
        .onKeyPress(characters: .decimalDigits) { press in
            guard let n = Int(press.characters), (1...5).contains(n) else { return .ignored }
            if session.focus == nil { session.focus = n } else { session.energy = n }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "yYnN")) { press in
            guard !session.intention.isEmpty else { return .ignored }
            session.intentionDone = press.characters.lowercased() == "y"
            return .handled
        }
        .onAppear { keysFocused = true }
    }

    private func save() {
        var s = session
        if let text = note.nilIfBlank { s.reflection = text }
        if endedEarly, let text = reason.nilIfBlank { s.outcomeReason = text }
        model.saveReflection(s)
        model.closePanel()
    }
}

/// ⌃⌥N: a timestamped line for the running session or the day.
struct NoteEntryView: View {
    let model: AppModel
    @State var parked: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.engine.isRunning && model.engine.active?.isOnBreak == false ? "Note on this session" : "Note for today")
                .font(.headline)
            TextField("What's on your mind?", text: $text, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(save)
            Toggle("Park it for after this block", isOn: $parked)
            HStack {
                Spacer()
                Button("Cancel", action: model.closePanel).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { focused = true }
    }

    private func save() {
        model.addNote(text, parked: parked)
        model.closePanel()
    }
}

/// ⌃⌥I: log an interruption without stopping the timer.
struct InterruptionEntryView: View {
    let model: AppModel
    @State private var kind: InterruptionKind = .external
    @State private var reason = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Log an interruption").font(.headline)
            Picker("Kind", selection: $kind) {
                Text("Me (⌘1)").tag(InterruptionKind.selfInitiated)
                Text("Someone else (⌘2)").tag(InterruptionKind.external)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField("Reason (optional)", text: $reason).textFieldStyle(.roundedBorder).onSubmit(save)
            HStack {
                Button("") { kind = .selfInitiated }.keyboardShortcut("1").hidden()
                Button("") { kind = .external }.keyboardShortcut("2").hidden()
                Spacer()
                Button("Cancel", action: model.closePanel).keyboardShortcut(.cancelAction)
                Button("Log", action: save).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func save() {
        model.logInterruption(kind: kind, reason: reason)
        model.closePanel()
    }
}

/// Back from an idle gap or sleep: keep it, drop it, or file it under another tag.
struct IdleReturnView: View {
    let model: AppModel
    let gap: IdleGap
    @State private var retagID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("You were away \(Fmt.duration(gap.duration))").font(.headline)
            Text("\(Fmt.time(gap.start)) – \(Fmt.time(gap.end)), during \(model.tags.tag(model.engine.session?.primaryTagID)?.name ?? "this session").")
                .foregroundStyle(.secondary)
            HStack {
                Button("Keep as work") { model.resolveIdle(.keep) }.keyboardShortcut("k", modifiers: [])
                Button("Discard") { model.resolveIdle(.discard) }.keyboardShortcut(.defaultAction)
            }
            Divider()
            HStack {
                TagPicker(title: "Or log it as", tags: model.tags, selection: $retagID)
                Button("Re-tag") { model.resolveIdle(.retag(retagID)) }
            }
        }
    }
}

struct AbandonView: View {
    let model: AppModel
    @State private var reason = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Abandon this session?").font(.headline)
            Text("Kept in your history as abandoned.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Why? (optional)", text: $reason).textFieldStyle(.roundedBorder).onSubmit(abandon)
            HStack {
                Spacer()
                Button("Cancel", action: model.closePanel).keyboardShortcut(.cancelAction)
                Button("Abandon", role: .destructive, action: abandon).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func abandon() {
        model.abandon(reason: reason)
        model.closePanel()
    }
}

/// Wraps small buttons onto as many lines as needed.
struct FlowRow<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += min(size.width, width) + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            let w = min(size.width, bounds.width)
            if x > bounds.minX, x + w > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: w, height: size.height))
            x += w + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
