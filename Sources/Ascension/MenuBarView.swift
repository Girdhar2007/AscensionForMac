import AscensionCore
import SwiftUI

struct MenuBarLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let title = model.menuBarTitle {
                // A dot shows while activity sampling records.
                Text((model.settings.activitySampling ? "● " : "") + title).monospacedDigit()
            } else {
                Image(systemName: model.settings.activitySampling ? "mountain.2.circle.fill" : "mountain.2.fill")
                    .accessibilityLabel(model.settings.activitySampling ? "Ascension, recording activity" : "Ascension")
            }
        }
        // The label always exists, so it lends its openWindow action to notifications and hotkeys.
        .onAppear { model.openWindowAction = openWindow }
    }
}

/// The click-open panel: live timer, controls, parking lot and today's total.
struct MenuBarView: View {
    let model: AppModel
    @State private var parked = ""

    var body: some View {
        let engine = model.engine
        VStack(alignment: .leading, spacing: 14) {
            if let active = engine.active {
                RunningHeader(model: model, active: active)
                controls(active)
                if !active.isOnBreak { parkingLot }
                TagBar(model: model)
            } else {
                FocusIntention(model: model)
                idleHeader
            }
            TopTasks(model: model)
            Divider()
            inbox
            GoalStrip(model: model)
            todayFooter
            NowPlayingRow(model: model)
            Divider()
            FocusSoundsMenu(model: model)
            HStack {
                Button("Open Ascension") { model.openMain() }
                Menu {
                    Toggle("Ocean theme", isOn: Binding(get: { model.settings.oceanTheme },
                                                         set: { v in model.updateSettings { $0.theme = v ? "ocean" : "system" } }))
                    Toggle("Floating mini-timer", isOn: Binding(get: { model.settings.miniTimer },
                                                                 set: { v in model.updateSettings { $0.miniTimer = v } }))
                    Button("Shut down the day…", action: model.openShutdownRitual)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("More")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 340)
        .oceanThemed(model.settings, density: .compact)
    }

    // MARK: Idle

    private var idleHeader: some View {
        RoundsLauncher(model: model)
    }

    // MARK: Running

    @ViewBuilder
    private func controls(_ active: ActiveTimer) -> some View {
        if active.isReflecting {
            VStack(alignment: .leading, spacing: 8) {
                Text("Block done. Your break starts when you've rated it.").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Rate block") { if let s = model.engine.session { model.showReflection(s) } }
                        .buttonStyle(.borderedProminent)
                    Button("Start break", action: model.reflectionDone)
                    Spacer()
                    Button(model.runPlan == nil ? "Skip break" : "Stop", action: model.stop)
                }
            }
        } else if active.isOnBreak {
            HStack {
                if model.runPlan != nil {
                    Button { model.endBreak() } label: { Label("Start next round", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button { model.endBreakOnly(); model.showQuickStart() } label: { Label("Start next", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                }
                Button("+5 min", action: model.extendBreak)
                Spacer()
                Button(model.runPlan == nil ? "End break" : "Stop") {
                    if model.runPlan == nil { model.endBreakOnly() } else { model.stop() }
                }
            }
        } else if active.phase == .overtime {
            VStack(alignment: .leading, spacing: 8) {
                Text("Overtime").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Take break", action: model.takeBreak).buttonStyle(.borderedProminent)
                    Button("+5 min", action: model.extend)
                    Spacer()
                    Button("End", action: model.stop)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        model.togglePause()
                    } label: {
                        Label(active.isPaused ? "Resume" : "Pause", systemImage: active.isPaused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    if active.isPaused {
                        Menu("Why?") {
                            Button("I paused myself") { model.retagLastPause(.selfInitiated) }
                            Button("Someone interrupted") { model.retagLastPause(.external) }
                        }
                        .fixedSize()
                    }
                    Button("+5", action: model.extend).help("Add 5 minutes")
                    Spacer()
                    Menu {
                        Button("Finish & take break", action: model.takeBreak)
                        Button(model.runPlan == nil ? "End without break" : "Stop all rounds", action: model.stop)
                        Divider()
                        Button("Abandon…", action: model.showAbandon)
                    } label: {
                        Label("Finish", systemImage: "stop.fill")
                    }
                    .fixedSize()
                }
                HStack {
                    Button("Interruption ⌃⌥I", action: model.showInterruption)
                    Button("Note ⌃⌥N") { model.showNote() }
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
    }

    private var parkingLot: some View {
        TextField("Park a stray thought for later…", text: $parked)
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                model.addNote(parked, parked: true)
                parked = ""
            }
    }

    // MARK: Inbox & today

    @ViewBuilder
    private var inbox: some View {
        let notes: [Note] = { _ = model.store.revision; return model.store.parkedNotes() }()
        if !notes.isEmpty, model.engine.active?.isOnBreak != false {
            VStack(alignment: .leading, spacing: 6) {
                Text("Parked (\(notes.count))").font(.subheadline.weight(.semibold))
                ForEach(notes.prefix(5)) { note in
                    HStack(alignment: .top) {
                        Button {
                            var n = note
                            n.parked = false
                            try? model.store.save(n)
                        } label: {
                            Image(systemName: "checkmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Done — keep it in today's notes")
                        Text(note.body).lineLimit(2)
                        Spacer()
                    }
                    .font(.callout)
                }
            }
        }
    }

    private var todayFooter: some View {
        let sum = model.todaySummary
        return HStack {
            VStack(alignment: .leading) {
                Text("Today").font(.caption).foregroundStyle(.secondary)
                Text(Fmt.duration(sum.focusSeconds)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text("\(sum.sessionsCompleted)/\(sum.sessionsTotal) blocks · \(sum.deepBlocks) deep")
                Text("\(sum.selfInterruptions + sum.externalInterruptions) interruptions")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct RunningHeader: View {
    let model: AppModel
    let active: ActiveTimer

    var body: some View {
        let engine = model.engine
        let now = model.now
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(timeText(engine: engine, now: now))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(active.phase == .overtime ? .orange : .primary)
                Spacer()
                Text(phaseText).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            if active.isOnBreak {
                Text("Break").foregroundStyle(.secondary)
            } else {
                let extra = model.tags.names(Array((engine.session?.allTagIDs ?? []).dropFirst()))
                TagLabel(tag: model.currentTag, path: (model.tags.path(engine.session?.primaryTagID).nilIfBlank ?? "")
                         + (extra.isEmpty ? "" : " + " + extra))
                if let intention = engine.session?.intention, !intention.isEmpty {
                    Text(intention).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                if let planned = engine.session?.plannedWorkSeconds, planned > 0 {
                    ProgressView(value: min(1, engine.workSeconds(now: now) / planned)).tint(Color(hex: model.currentTag?.colorHex ?? "#0072B2"))
                }
            }
        }
    }

    private var phaseText: String {
        if active.isReflecting { return "BLOCK DONE" }
        if let round = model.roundLabel?.uppercased() {
            return active.isOnBreak ? "BREAK · " + round : active.isPaused ? "PAUSED · " + round : round
        }
        if active.isOnBreak { return "BREAK" }
        if active.isPaused { return "PAUSED" }
        if active.idleSince != nil { return "AWAY" }
        if active.phase == .overtime { return "OVERTIME" }
        return active.preset.mode == .flowtime ? "FLOWTIME" : active.preset.name.uppercased()
    }

    private func timeText(engine: TimerEngine, now: Date) -> String {
        if active.isReflecting { return Fmt.clock(engine.workSeconds(now: now)) }
        if active.isOnBreak {
            let r = engine.breakRemaining(now: now) ?? 0
            return r >= 0 ? Fmt.clock(r) : "+" + Fmt.clock(r)
        }
        if let r = engine.workRemaining(now: now) { return r >= 0 ? Fmt.clock(r) : "+" + Fmt.clock(r) }
        return Fmt.clock(engine.workSeconds(now: now))
    }
}

/// The intention for this focus. It carries into each block until you mark it done and move on.
struct FocusIntention: View {
    @Bindable var model: AppModel
    @State private var draft = ""
    @State private var editing = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        if model.currentFocus.isEmpty || editing {
            TextField("What's the intention for this focus?", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onSubmit {
                    model.currentFocus = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    editing = false
                }
                .onAppear { draft = model.currentFocus }
        } else {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "scope").foregroundStyle(.tint)
                Text(model.currentFocus).font(.body.weight(.medium)).lineLimit(3)
                Spacer()
                Button {
                    draft = model.currentFocus
                    editing = true
                    fieldFocused = true
                } label: { Image(systemName: "pencil") }
                .help("Change")
                Button(action: model.finishFocus) { Image(systemName: "checkmark.circle") }
                    .help("Done, move on")
            }
            .buttonStyle(.borderless)
            .padding(10)
            .cardBackground(0.5, cornerRadius: 10)
        }
    }
}

/// S-13 / T-18: today's top 3 tasks, each one tap from a block.
private struct TopTasks: View {
    let model: AppModel

    var body: some View {
        let _ = model.store.revision
        let tasks = model.store.topTasks(dayKey: model.todayKey)
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Top 3").font(.subheadline.weight(.semibold))
                ForEach(tasks) { t in
                    HStack {
                        Button {
                            var d = t
                            d.doneAt = Date()
                            try? model.store.save(d)
                        } label: { Image(systemName: "circle") }
                        .buttonStyle(.borderless)
                        .help("Mark done")
                        Image(systemName: model.tags.tag(t.tagID)?.icon ?? "circle.dashed")
                            .foregroundStyle(Color(hex: model.tags.tag(t.tagID)?.colorHex ?? "#999999")).font(.caption)
                        Text(t.title).lineLimit(1)
                        Spacer()
                        if model.engine.active == nil {
                            Button { model.start(task: t) } label: { Image(systemName: "play.fill") }
                                .buttonStyle(.borderless).help("Start a block on this")
                        }
                    }
                    .font(.callout)
                }
            }
        }
    }
}

/// Active goals, one line each: on/off pace and what's left.
private struct GoalStrip: View {
    let model: AppModel

    var body: some View {
        let _ = model.store.revision
        let goals = model.store.goals().filter { $0.status == .active && $0.parentID == nil }.prefix(3)
        if !goals.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(goals)) { g in
                    let p = model.store.progress(of: g)
                    let (_, color) = GoalFormat.status(g, p)
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text(g.title).lineLimit(1)
                        Spacer()
                        Text(GoalFormat.progress(g, p)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                    .font(.caption)
                    .help(GoalFormat.runway(g, p) ?? "")
                }
            }
        }
    }
}

/// Remembered wheel values, shared by the menu bar and the start panel.
enum WheelKeys {
    static let minutes = "wheelMinutes", breakMinutes = "wheelBreak", rounds = "wheelRounds", flow = "wheelFlow"
}

/// Focus, break and rounds wheels (and Flow). Values are remembered between runs.
struct RoundWheels: View {
    let model: AppModel
    @Binding var minutes: Int
    @Binding var breakMinutes: Int
    @Binding var rounds: Int
    @Binding var flow: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Spacer()
                // Saved presets (Settings › General) fill in the wheels.
                Menu {
                    ForEach(model.settings.presets) { p in
                        Button(p.mode == .flowtime ? p.name : "\(p.name) · \(p.workMinutes)/\(p.shortBreakMinutes)") {
                            if p.mode == .flowtime { flow = true } else {
                                flow = false
                                minutes = min(90, max(1, p.workMinutes))
                                breakMinutes = min(30, max(1, p.shortBreakMinutes))
                            }
                        }
                    }
                } label: { Image(systemName: "list.bullet") }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Presets")
                Toggle("Flow", isOn: $flow)
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Count up instead of down; each break is sized to the work")
            }
            HStack(alignment: .top, spacing: 14) {
                column("Focus", unit: "min") { MinuteWheel(value: $minutes, range: 1...90, rowHeight: 38, name: "Focus minutes") }
                    .opacity(flow ? 0.35 : 1).disabled(flow)
                column("Break", unit: "min") { MinuteWheel(value: $breakMinutes, range: 1...30, rowHeight: 38, name: "Break minutes") }
                    .opacity(flow ? 0.35 : 1).disabled(flow)
                column("Rounds", unit: "×") { MinuteWheel(value: $rounds, range: 1...12, rowHeight: 38, name: "Rounds") }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func column<W: View>(_ title: String, unit: String, @ViewBuilder wheel: () -> W) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            wheel().frame(width: 78)
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// "4 × 25 min, 5-min breaks · until 11:40"
    static func summary(minutes: Int, breakMinutes: Int, rounds: Int, flow: Bool) -> String {
        if flow { return rounds == 1 ? "Flow" : "Flow · \(rounds) rounds" }
        let total = rounds * minutes + (rounds - 1) * breakMinutes
        let end = Date().addingTimeInterval(Double(total * 60))
        let shape = rounds == 1 ? "\(minutes) min" : "\(rounds) × \(minutes) min, \(breakMinutes)-min breaks"
        return "\(shape) · until \(Fmt.time(end))"
    }
}

/// The menu bar's start: wheels, then one button that starts the timer straight away.
struct RoundsLauncher: View {
    let model: AppModel
    @State private var minutes = 25
    @State private var breakMinutes = 5
    @State private var rounds = 1
    @State private var flow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundWheels(model: model, minutes: $minutes, breakMinutes: $breakMinutes, rounds: $rounds, flow: $flow)
            TagBar(model: model)
            Button {
                model.startRun(focusMinutes: minutes, breakMinutes: breakMinutes, rounds: rounds, flow: flow)
            } label: {
                VStack(spacing: 2) {
                    Label("Start session", systemImage: "play.fill").font(.headline)
                    Text(RoundWheels.summary(minutes: minutes, breakMinutes: breakMinutes, rounds: rounds, flow: flow))
                        .font(.caption).opacity(0.85)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .onAppear { load() }
        .onChange(of: minutes) { _, v in model.store.setValue(v, forKey: WheelKeys.minutes) }
        .onChange(of: breakMinutes) { _, v in model.store.setValue(v, forKey: WheelKeys.breakMinutes) }
        .onChange(of: rounds) { _, v in model.store.setValue(v, forKey: WheelKeys.rounds) }
        .onChange(of: flow) { _, v in model.store.setValue(v, forKey: WheelKeys.flow) }
    }

    private func load() {
        minutes = model.store.value(Int.self, forKey: WheelKeys.minutes) ?? 25
        breakMinutes = model.store.value(Int.self, forKey: WheelKeys.breakMinutes) ?? 5
        rounds = model.store.value(Int.self, forKey: WheelKeys.rounds) ?? 1
        flow = model.store.value(Bool.self, forKey: WheelKeys.flow) ?? false
    }
}

/// A wheel of 1…N minutes.
struct MinuteWheel: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var rowHeight: CGFloat = 24
    var name = "Minutes"

    var body: some View {
        ValueWheel(values: Array(range), selection: $value, accessibilityName: name, rowHeight: rowHeight) { Text("\($0)") }
    }
}

/// Pick, create, edit and order tags without leaving the menu bar.
struct TagBar: View {
    let model: AppModel
    /// When set, chips toggle tags in this binding (start panel, block editor) instead of the running block.
    /// Several tags can be picked; the first is the main one.
    var selection: Binding<[UUID]>? = nil
    /// What the empty choice is called ("Any tag" for goals, where it means all work counts).
    var noneLabel = "No tag"

    enum Mode: Equatable { case chips, list, edit(UUID) }

    @State private var mode: Mode = .chips
    @State private var adding = false
    @State private var newName = ""
    @State private var newParent: UUID?
    @FocusState private var nameFocused: Bool

    var body: some View {
        let tags = model.tags
        let picked = selection?.wrappedValue ?? model.selectedTagIDs
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(header).font(.subheadline.weight(.semibold))
                Spacer()
                if mode == .chips {
                    Menu {
                        Button("Sort A–Z") { sort(.name) }
                        Button("Sort by most used (30 days)") { sort(.usage) }
                        Divider()
                        Button("Edit tags…") { mode = .list }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Sort and edit tags")
                    Button {
                        adding.toggle()
                        nameFocused = adding
                    } label: {
                        Image(systemName: adding ? "xmark" : "plus")
                    }
                    .buttonStyle(.borderless)
                    .help(adding ? "Cancel" : "New tag")
                } else {
                    Button("Done") { mode = mode == .list ? .chips : .list }.buttonStyle(.borderless)
                }
            }
            if adding, mode == .chips {
                HStack(spacing: 6) {
                    TextField("New tag name", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onSubmit(create)
                    Menu(tags.tag(newParent).map { "in \($0.name)" } ?? "Top level") {
                        Button("Top level") { newParent = nil }
                        Divider()
                        ForEach(tags.flattened(), id: \.tag.id) { item in
                            Button(String(repeating: "   ", count: item.depth) + item.tag.name) { newParent = item.tag.id }
                        }
                    }
                    .fixedSize()
                    Button("Add", action: create).disabled(newName.nilIfBlank == nil)
                }
            }
            switch mode {
            case .chips:
                FlowLayout(spacing: 6) {
                    chip(nil, depth: 0, selected: picked.isEmpty, main: false)
                    ForEach(tags.flattened(), id: \.tag.id) { item in
                        chip(item.tag, depth: item.depth, selected: picked.contains(item.tag.id),
                             main: picked.count > 1 && picked.first == item.tag.id)
                    }
                }
            case .list:
                TagOrderEditor(model: model) { mode = .edit($0) }
            case .edit(let id):
                if let tag = tags.tag(id) {
                    TagQuickEditor(model: model, tag: tag) { mode = .list }
                        .id(id)
                } else {
                    Color.clear.frame(height: 0).onAppear { mode = .list }
                }
            }
        }
    }

    private var header: String {
        switch mode {
        case .chips: "Tag"
        case .list: "Edit tags"
        case .edit: "Edit tag"
        }
    }

    private func chip(_ tag: Tag?, depth: Int, selected: Bool, main: Bool) -> some View {
        let color = tag.map { Color(hex: $0.colorHex) } ?? .secondary
        return Button {
            choose(tag?.id)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: tag?.icon ?? "circle.dashed").foregroundStyle(color).font(.caption)
                Text((depth > 0 ? "› " : "") + (tag?.name ?? noneLabel)).lineLimit(1)
                if selected, tag != nil { Image(systemName: main ? "star.fill" : "checkmark").font(.caption2) }
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(selected ? color.opacity(0.22) : Color.secondary.opacity(0.1), in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? color : .clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(tag.map { model.tags.path($0.id) + (main ? " (main tag)" : "") } ?? "Clear tags")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if let tag {
                Button("Edit…") { mode = .edit(tag.id) }
                Button("Archive") {
                    var t = tag
                    t.archived = true
                    model.attempt { try model.store.save(t) }
                }
            }
        }
    }

    private func create() {
        guard let name = newName.nilIfBlank else { return }
        model.attempt {
            let tag = try model.store.addTag(name: name, parentID: newParent)
            choose(tag.id)   // adds it to the picked tags
        }
        newName = ""
        newParent = nil
        adding = false
    }

    private func sort(_ by: TagSort) {
        model.attempt { try model.store.sortTags(by: by) }
    }

    /// Toggles a tag in or out; nil clears them all.
    private func choose(_ id: UUID?) {
        guard let selection else { model.toggleTag(id); return }
        guard let id else { selection.wrappedValue = []; return }
        if let i = selection.wrappedValue.firstIndex(of: id) { selection.wrappedValue.remove(at: i) }
        else { selection.wrappedValue.append(id) }
    }
}

/// Every tag, archived ones included. Drag a tag onto another to nest it, onto "Top level" to un-nest;
/// arrows reorder within a level, the pencil edits.
struct TagOrderEditor: View {
    let model: AppModel
    var onEdit: (UUID) -> Void = { _ in }

    var body: some View {
        let items = model.tags.flattened(includeArchived: true)
        VStack(spacing: 2) {
            TopLevelDropZone(model: model)
            ForEach(items, id: \.tag.id) { item in
                let siblings = items.filter { $0.tag.parentID == item.tag.parentID }.map(\.tag.id)
                let index = siblings.firstIndex(of: item.tag.id) ?? 0
                TagDropRow(model: model, tag: item.tag) {
                    HStack(spacing: 6) {
                        Image(systemName: item.tag.icon).foregroundStyle(Color(hex: item.tag.colorHex)).font(.caption)
                        Text(item.tag.name).lineLimit(1)
                        if item.tag.archived { Image(systemName: "archivebox").font(.caption2).foregroundStyle(.secondary) }
                        Spacer()
                        Button { onEdit(item.tag.id) } label: { Image(systemName: "pencil") }.help("Edit")
                        Button { move(item.tag.id, -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0).help("Move up")
                        Button { move(item.tag.id, 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == siblings.count - 1).help("Move down")
                    }
                    .buttonStyle(.borderless)
                    .opacity(item.tag.archived ? 0.55 : 1)
                    .padding(.leading, CGFloat(item.depth) * 16)
                    .padding(.vertical, 2)
                }
                .onTapGesture(count: 2) { onEdit(item.tag.id) }
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func move(_ id: UUID, _ delta: Int) {
        model.attempt { try model.store.moveTag(id, by: delta) }
    }
}

/// A tag row you can drag, and drop another tag onto to nest it underneath.
struct TagDropRow<Content: View>: View {
    let model: AppModel
    let tag: Tag
    @ViewBuilder var content: () -> Content
    @State private var targeted = false

    var body: some View {
        content()
            .contentShape(Rectangle())
            .background(targeted ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .draggable(tag.id.uuidString) {
                Label(tag.name, systemImage: tag.icon).padding(6).background(.regularMaterial, in: Capsule())
            }
            .dropDestination(for: String.self) { ids, _ in
                nest(ids, under: tag.id)
            } isTargeted: { targeted = $0 }
    }

    private func nest(_ ids: [String], under parent: UUID?) -> Bool {
        var moved = false
        for id in ids.compactMap(UUID.init(uuidString:)) where id != parent {
            model.attempt { moved = try model.store.setParent(id, to: parent) || moved }
        }
        return moved
    }
}

/// Drop a tag here to move it back to the top level.
struct TopLevelDropZone: View {
    let model: AppModel
    @State private var targeted = false

    var body: some View {
        Label("Top level", systemImage: "arrow.up.to.line")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.4)))
            .dropDestination(for: String.self) { ids, _ in
                var moved = false
                for id in ids.compactMap(UUID.init(uuidString:)) {
                    model.attempt { moved = try model.store.setParent(id, to: nil) || moved }
                }
                return moved
            } isTargeted: { targeted = $0 }
            .help("Drop a tag here to un-nest it")
    }
}

/// One tag: name, colour, icon, archive, delete. Saves as you go.
struct TagQuickEditor: View {
    let model: AppModel
    @State var tag: Tag
    var onClose: (() -> Void)?
    @State private var confirmingDelete = false

    static let icons = [
        "circle.fill", "star.fill", "heart.fill", "flag.fill", "bolt.fill", "flame.fill", "leaf.fill", "drop.fill",
        "book.fill", "graduationcap.fill", "pencil", "doc.text.fill", "folder.fill", "tray.full.fill", "archivebox.fill", "paperplane.fill",
        "briefcase.fill", "laptopcomputer", "desktopcomputer", "keyboard.fill", "chart.line.uptrend.xyaxis", "chart.pie.fill", "dollarsign.circle.fill", "cart.fill",
        "brain.head.profile", "lightbulb.fill", "sparkles", "wand.and.stars", "paintbrush.fill", "camera.fill", "music.note", "headphones",
        "figure.run", "dumbbell.fill", "bicycle", "sportscourt.fill", "fork.knife", "cup.and.saucer.fill", "bed.double.fill", "moon.fill",
        "house.fill", "building.2.fill", "globe", "airplane", "car.fill", "person.fill", "person.2.fill", "bubble.left.fill",
        "envelope.fill", "phone.fill", "calendar", "clock.fill", "hammer.fill", "wrench.and.screwdriver.fill", "flask.fill", "gamecontroller.fill",
    ]

    var body: some View {
        let color = Color(hex: tag.colorHex)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: tag.icon).foregroundStyle(color).font(.title3)
                TextField("Name", text: $tag.name).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 6) {
                ForEach(TagPalette.colors, id: \.self) { hex in
                    Button { tag.colorHex = hex } label: {
                        Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(.primary, lineWidth: tag.colorHex == hex ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 26), spacing: 4)], spacing: 4) {
                ForEach(Self.icons, id: \.self) { name in
                    Button { tag.icon = name } label: {
                        Image(systemName: name)
                            .frame(width: 26, height: 24)
                            .foregroundStyle(tag.icon == name ? color : .secondary)
                            .background(tag.icon == name ? color.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
            }
            if confirmingDelete {
                HStack {
                    Text("Delete \(tag.name)?").font(.callout)
                    Spacer()
                    Button("Cancel") { confirmingDelete = false }
                    Button("Delete", role: .destructive, action: delete)
                }
            } else {
                HStack(spacing: 14) {
                    Button { tag.archived.toggle() } label: {
                        Label(tag.archived ? "Unarchive" : "Archive", systemImage: tag.archived ? "tray.and.arrow.up" : "archivebox")
                    }
                    .help("Archived tags are hidden from pickers but keep their history")
                    Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete", systemImage: "trash") }
                        .foregroundStyle(.red)
                        .help("Sessions keep their time but become untagged")
                    Spacer()
                    if let onClose { Button("Done", action: onClose).keyboardShortcut(.defaultAction).buttonStyle(.bordered) }
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .onChange(of: tag) { _, new in
            guard new.name.nilIfBlank != nil else { return }
            try? model.store.save(new)
        }
    }

    private func delete() {
        let id = tag.id
        model.attempt { try model.store.deleteTag(id) }
        if model.settings.lastTagID == id { model.updateSettings { $0.lastTagID = nil } }
        onClose?()
    }
}
