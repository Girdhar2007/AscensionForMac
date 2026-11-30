import AppKit
import AscensionCore
import SwiftUI
import UniformTypeIdentifiers

/// Touch ID gate when the journal lock is on.
struct JournalGate: View {
    let model: AppModel
    @State private var unlocked = false

    var body: some View {
        if !model.settings.journalLock || unlocked || model.journalLock.isUnlocked {
            JournalView(model: model)
        } else {
            VStack(spacing: 14) {
                Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.secondary)
                Text("Your journal is locked").font(.title2.weight(.semibold))
                Button("Unlock with Touch ID") { unlock() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear(perform: unlock)
        }
    }

    private func unlock() { model.journalLock.unlock { unlocked = $0 } }
}

/// Sections of a journal day. You add the ones you want as tiles.
enum JournalTile: String, CaseIterable, Identifiable {
    case morning, done, wins, blockers, mood, prompt, top3, firstBlock, notes, mentions, attachments, onThisDay, weekly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .morning: "Intention"
        case .done: "Done"
        case .wins: "Wins"
        case .blockers: "Blockers"
        case .mood: "Energy & mood"
        case .prompt: "Prompt"
        case .top3: "Tomorrow's top 3"
        case .firstBlock: "First block tomorrow"
        case .notes: "Notes"
        case .mentions: "Tags mentioned"
        case .attachments: "Attachments"
        case .onThisDay: "On this day"
        case .weekly: "Weekly review"
        }
    }

    var icon: String {
        switch self {
        case .morning: "sun.max"
        case .done: "checkmark.circle"
        case .wins: "trophy"
        case .blockers: "exclamationmark.triangle"
        case .mood: "face.smiling"
        case .prompt: "questionmark.bubble"
        case .top3: "list.number"
        case .firstBlock: "play.circle"
        case .notes: "note.text"
        case .mentions: "number"
        case .attachments: "paperclip"
        case .onThisDay: "clock.arrow.circlepath"
        case .weekly: "calendar.badge.checkmark"
        }
    }

    /// Wide tiles take a full row; the rest pair up side by side.
    var wide: Bool { [.done, .notes, .attachments, .weekly].contains(self) }
}

/// One thing on a journal page: a built-in tile or a topic you dragged in.
enum PageItem: Hashable, Identifiable {
    case tile(JournalTile)
    case topic(UUID)

    var id: String { key }

    /// How it's stored in `JournalEntry.tiles`.
    var key: String {
        switch self {
        case .tile(let t): t.rawValue
        case .topic(let id): "topic:" + id.uuidString
        }
    }

    init?(key: String) {
        if key.hasPrefix("topic:") {
            guard let id = UUID(uuidString: String(key.dropFirst(6))) else { return nil }
            self = .topic(id)
        } else if let t = JournalTile(rawValue: key) {
            self = .tile(t)
        } else {
            return nil
        }
    }

    var wide: Bool { if case .tile(let t) = self { t.wide } else { false } }
}

extension JournalTopic.Kind {
    var icon: String {
        switch self {
        case .session: "timer"
        case .tag: "tag"
        case .goal: "flag"
        case .task: "checklist"
        case .prompt: "questionmark.bubble"
        case .custom: "text.bubble"
        }
    }

    var placeholder: String {
        switch self {
        case .session: "How did it go?"
        case .tag: "What's going on with it?"
        case .goal: "Where are you with it?"
        case .task: "What's left?"
        case .prompt, .custom: "Write…"
        }
    }
}

/// A journal day: drag tiles and topics in from the side panel (or click them), drag cards to reorder.
/// Drag payloads are strings: "move:<item key>" within the page, "add:<kind>:<value>" from the panel,
/// and plain text from other apps becomes a topic of its own.
struct JournalView: View {
    let model: AppModel
    @State private var entry = JournalEntry(dayKey: "")
    @State private var loadedKey = ""
    @State private var editingBody = false
    @State private var showRitual = false
    @State private var showDigest = false
    @AppStorage("journalPalette") private var showPalette = true

    private var settings: AppSettings { model.settings }

    var body: some View {
        let clock = model.clock
        let today = clock.dayDate(for: model.minute)
        let day = model.journalDay ?? today
        let key = clock.dayKey(for: clock.interval(forDay: day).start)
        let _ = model.store.revision
        let items = currentItems(day: day)

        HStack(spacing: 0) {
            ResponsiveScroll(minWidth: 440) {
                VStack(alignment: .leading, spacing: 16) {
                    header(day: day, today: today)
                    ForEach(rows(items), id: \.first!.key) { row in
                        AdaptiveStack(threshold: 760, spacing: 14) {
                            ForEach(row) { item in card(item, items: items, day: day, key: key) }
                        }
                    }
                    PageDropZone(empty: items.isEmpty,
                                 onText: { accept($0, before: nil, items: items, day: day, key: key) },
                                 onFiles: { attach($0, items: items, key: key) })
                }
                .padding(24)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
            if showPalette {
                Divider()
                JournalPalette(model: model, day: day, key: key, entry: entry, items: items) {
                    accept($0, before: nil, items: items, day: day, key: key)
                }
                .frame(width: 250)
            }
        }
        .environment(\.openURL, OpenURLAction { url in model.follow(url) })
        .task(id: key) { load(key) }
        .onChange(of: entry) { _, new in
            guard new.dayKey == loadedKey else { return }
            var e = new
            e.updatedAt = Date()
            try? model.store.save(e)
        }
        .onAppear {
            if model.ritualRequested { model.ritualRequested = false; showRitual = true }
        }
        .onChange(of: model.ritualRequested) { _, requested in
            if requested { model.ritualRequested = false; showRitual = true }
        }
        .sheet(isPresented: $showRitual) {
            ShutdownRitualView(model: model, entry: $entry, day: day)
        }
        .sheet(isPresented: $showDigest) {
            MonthlyDigestView(model: model, month: day)
        }
    }

    // MARK: Page

    /// This day's items, or the default tiles (plus the weekly review on review day).
    private func currentItems(day: Date) -> [PageItem] {
        var raw = entry.tiles ?? settings.journalTiles
        if entry.tiles == nil, model.clock.calendar.component(.weekday, from: day) == settings.weeklyReviewWeekday,
           !raw.contains("weekly") {
            raw.append("weekly")
        }
        let topicIDs = Set(entry.topics.map(\.id))
        return raw.compactMap(PageItem.init(key:)).filter { item in
            if case .topic(let id) = item { return topicIDs.contains(id) }
            return true
        }
    }

    /// Wide tiles alone; the rest in pairs.
    private func rows(_ items: [PageItem]) -> [[PageItem]] {
        var rows: [[PageItem]] = []
        var pending: PageItem?
        for item in items {
            if item.wide {
                if let p = pending { rows.append([p]); pending = nil }
                rows.append([item])
            } else if let p = pending {
                rows.append([p, item])
                pending = nil
            } else {
                pending = item
            }
        }
        if let p = pending { rows.append([p]) }
        return rows
    }

    /// Saves the day's layout. Built-in tiles also become the default for new days; topics stay with this day.
    private func setItems(_ items: [PageItem]) {
        let raw = items.map(\.key)
        entry.tiles = raw
        entry.topics.removeAll { !raw.contains($0.tileKey) }
        model.updateSettings { $0.journalTiles = raw.filter { $0 != "weekly" && !$0.hasPrefix("topic:") } }
    }

    /// Handles a drop or a click from the panel. Returns false when there's nothing to add.
    @discardableResult
    private func accept(_ payload: String, before target: PageItem?, items: [PageItem], day: Date, key: String) -> Bool {
        var list = items
        let item: PageItem
        if payload.hasPrefix("move:") {
            guard let moved = PageItem(key: String(payload.dropFirst(5))), moved != target, list.contains(moved) else { return false }
            list.removeAll { $0 == moved }
            item = moved
        } else if payload.hasPrefix("add:") {
            guard let made = makeItem(String(payload.dropFirst(4)), key: key) else { return false }
            if list.contains(made) { return true }
            item = made
        } else {
            // Text dragged in from another app: a short line is the topic, anything longer is what you wrote.
            guard let text = payload.nilIfBlank else { return false }
            let oneLine = !text.contains("\n") && text.count <= 60
            let topic = JournalTopic(kind: .custom, title: oneLine ? text : "Note", text: oneLine ? "" : text)
            entry.topics.append(topic)
            item = .topic(topic.id)
        }
        if let target, let i = list.firstIndex(of: target) { list.insert(item, at: i) } else { list.append(item) }
        setItems(list)
        return true
    }

    /// "tile:wins", "session:<id>", "tag:<id>", "goal:<id>", "task:<id>", "prompt:<text>", "custom:<title>".
    private func makeItem(_ spec: String, key: String) -> PageItem? {
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        guard let kind = parts.first else { return nil }
        let value = parts.count > 1 ? parts[1] : ""
        if kind == "tile" { return JournalTile(rawValue: value).map(PageItem.tile) }
        guard let topicKind = JournalTopic.Kind(rawValue: kind) else { return nil }
        let ref = UUID(uuidString: value)
        // The same block, tag, goal or prompt only once per day.
        if let existing = entry.topics.first(where: { $0.kind == topicKind && (ref != nil ? $0.ref == ref : $0.title == value) }) {
            return .topic(existing.id)
        }
        let title: String?
        switch topicKind {
        case .session: title = ref.flatMap(model.store.session).map { sessionTitle($0) }
        case .tag: title = model.tags.tag(ref)?.name
        case .goal: title = ref.flatMap(model.store.goal)?.title
        case .task: title = model.store.tasks(dayKey: key).first { $0.id == ref }?.title
        case .prompt, .custom: title = value.nilIfBlank
        }
        guard let title else { return nil }
        let topic = JournalTopic(kind: topicKind, ref: ref, title: title)
        entry.topics.append(topic)
        return .topic(topic.id)
    }

    private func sessionTitle(_ s: Session) -> String {
        let tag = model.tags.tag(s.primaryTagID)?.name
        return [tag, s.intention.nilIfBlank].compactMap { $0 }.joined(separator: " · ").nilIfBlank ?? "Focus block"
    }

    private func attach(_ urls: [URL], items: [PageItem], key: String) -> Bool {
        var added = false
        for url in urls where (try? model.store.attach(file: url, dayKey: key)) != nil { added = true }
        if added, !items.contains(.tile(.attachments)) { setItems(items + [.tile(.attachments)]) }
        return added
    }

    @ViewBuilder
    private func card(_ item: PageItem, items: [PageItem], day: Date, key: String) -> some View {
        let drop = { (payload: String) in accept(payload, before: item, items: items, day: day, key: key) }
        let remove = { setItems(items.filter { $0 != item }) }
        switch item {
        case .tile(let tile):
            TileCard(icon: tile.icon, title: tile == .prompt ? (entry.prompt ?? tile.title) : tile.title, dragKey: item.key,
                     confirmRemove: false, onRemove: remove, onDrop: drop) {
                content(tile, day: day, key: key)
            }
        case .topic(let id):
            if let i = entry.topics.firstIndex(where: { $0.id == id }) {
                let topic = entry.topics[i]
                TileCard(icon: topic.kind.icon, title: topic.title, dragKey: item.key,
                         confirmRemove: !topic.text.isEmpty, onRemove: remove, onDrop: drop) {
                    TopicTile(model: model, day: day, key: key, topic: $entry.topics[i])
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ tile: JournalTile, day: Date, key: String) -> some View {
        switch tile {
        case .morning:
            TextField("One line for today", text: $entry.morningIntention).textFieldStyle(.roundedBorder)
        case .done:
            DoneTile(model: model, day: day, key: key, extra: $entry.done)
        case .wins:
            TextEditorField(placeholder: "One small win", text: $entry.wins)
        case .blockers:
            TextEditorField(placeholder: "What got in the way?", text: $entry.blockers)
        case .mood:
            RatingPicker(title: "Energy", value: $entry.energy)
            RatingPicker(title: "Mood", value: $entry.mood)
        case .prompt:
            TextEditorField(placeholder: "", text: $entry.promptAnswer)
        case .top3:
            ForEach(0..<3, id: \.self) { i in
                TextField("\(i + 1).", text: $entry.tomorrowTop3[i]).textFieldStyle(.roundedBorder)
            }
            Button { addTop3AsTasks(day: day) } label: { Label("Add to tomorrow's tasks", systemImage: "plus.circle") }
                .buttonStyle(.borderless)
                .disabled(entry.tomorrowTop3.allSatisfy { $0.nilIfBlank == nil })
        case .firstBlock:
            FirstBlockEditor(model: model, block: $entry.firstBlock)
        case .notes:
            HStack {
                Spacer()
                Toggle("Edit", isOn: $editingBody).toggleStyle(.switch).controlSize(.small)
            }
            if editingBody || entry.body.isEmpty {
                TextEditorField(placeholder: "Markdown, [[2026-10-17]] links, #tags", text: $entry.body, minHeight: 120)
            } else {
                Text(Markdown.render(entry.body)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        case .mentions:
            MentionsTile(model: model, day: day, text: entry.fullText)
        case .attachments:
            AttachmentsView(model: model, dayKey: key)
        case .onThisDay:
            OnThisDay(model: model, day: day)
        case .weekly:
            WeeklyReviewView(model: model, day: day)
        }
    }

    // MARK: Pieces

    private func load(_ key: String) {
        var e = model.store.journalEntry(dayKey: key) ?? JournalEntry(dayKey: key)
        if e.prompt == nil { e.prompt = JournalPrompts.prompt(forDayKey: key, library: settings.journalPrompts) }
        loadedKey = ""
        entry = e
        loadedKey = key
        editingBody = false
    }

    private func header(day: Date, today: Date) -> some View {
        AdaptiveStack(threshold: 760, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day == today ? "Today" : day.formatted(.dateTime.weekday(.wide)))
                    .font(.largeTitle.weight(.semibold))
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide).year())).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                ControlGroup {
                    Button { model.journalDay = model.clock.addingDays(-1, to: day) } label: { Image(systemName: "chevron.left") }
                    Button("Today") { model.journalDay = nil }.disabled(day == today)
                    Button { model.journalDay = model.clock.addingDays(1, to: day) } label: { Image(systemName: "chevron.right") }
                        .disabled(day >= today)
                }
                .fixedSize()
                Button { showDigest = true } label: { Image(systemName: "calendar.badge.clock") }
                    .help("Monthly digest")
                Button { showRitual = true } label: { Label("Shut down", systemImage: "moon.stars") }
                    .buttonStyle(.borderedProminent)
                    .help("Review today, reflect, plan tomorrow")
                Button { withAnimation(.snappy) { showPalette.toggle() } } label: { Image(systemName: "sidebar.right") }
                    .help(showPalette ? "Hide what you can add" : "Show what you can add")
            }
        }
    }

    private func addTop3AsTasks(day: Date) {
        let tomorrow = model.clock.addingDays(1, to: day)
        let key = model.clock.dayKey(for: model.clock.interval(forDay: tomorrow).start)
        let existing = Set(model.store.tasks(dayKey: key).map(\.title))
        for (i, title) in entry.tomorrowTop3.enumerated() {
            guard let t = title.nilIfBlank, !existing.contains(t) else { continue }
            try? model.store.save(TaskItem(title: t, dayKey: key, sortOrder: i))
        }
    }
}

/// A card on the page: drag its title bar to move it; drop anything on it to insert before it.
private struct TileCard<Content: View>: View {
    let icon: String
    let title: String
    let dragKey: String
    /// Ask first when removing would throw away writing.
    let confirmRemove: Bool
    var onRemove: () -> Void
    var onDrop: (String) -> Bool
    @ViewBuilder var content: () -> Content
    @State private var targeted = false
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(title).font(.headline).lineLimit(2)
                Spacer()
                Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.tertiary)
                Button { if confirmRemove { confirming = true } else { onRemove() } } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove")
            }
            .contentShape(Rectangle())
            .draggable("move:" + dragKey) {
                Label(title, systemImage: icon).padding(6).background(.regularMaterial, in: Capsule())
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground(0.35, cornerRadius: 12)
        .overlay(alignment: .top) {
            // Where a drop lands: just above this card.
            Capsule().fill(Color.accentColor).frame(height: 3).offset(y: -8).opacity(targeted ? 1 : 0)
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: targeted ? 1.5 : 0))
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first else { return false }
            return onDrop(first)
        } isTargeted: { targeted = $0 }
        .confirmationDialog("Remove “\(title)” and what you wrote?", isPresented: $confirming) {
            Button("Remove", role: .destructive, action: onRemove)
        }
    }
}

/// The end of the page: drop topics, text or files here.
private struct PageDropZone: View {
    let empty: Bool
    var onText: (String) -> Bool
    var onFiles: ([URL]) -> Bool
    @State private var targeted = false

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.35))
            .background(targeted ? Color.accentColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .frame(height: empty ? 180 : 64)
            .overlay {
                Label(empty ? "Drag in what you want to write about" : "Drop here", systemImage: "square.and.arrow.down")
                    .foregroundStyle(.secondary)
            }
            .onDrop(of: [.fileURL, .utf8PlainText], isTargeted: $targeted) { providers in
                for p in providers {
                    if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                        _ = p.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            Task { @MainActor in _ = onFiles([url]) }
                        }
                    } else {
                        _ = p.loadObject(ofClass: String.self) { text, _ in
                            guard let text else { return }
                            Task { @MainActor in _ = onText(text) }
                        }
                    }
                }
                return !providers.isEmpty
            }
    }
}

/// A topic you dragged in: what it's about, then space to write.
private struct TopicTile: View {
    let model: AppModel
    let day: Date
    let key: String
    @Binding var topic: JournalTopic

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            context
            TextEditorField(placeholder: topic.kind.placeholder, text: $topic.text)
        }
    }

    @ViewBuilder private var context: some View {
        switch topic.kind {
        case .session:
            if let id = topic.ref, let s = model.store.session(id) {
                let work = model.store.segments(overlapping: DateInterval(start: s.start, end: s.end ?? Date()))
                    .filter { $0.sessionID == id && $0.kind.isWork }.reduce(0) { $0 + $1.duration(now: Date()) }
                VStack(alignment: .leading, spacing: 3) {
                    Text([Fmt.time(s.start) + (s.end.map { "–" + Fmt.time($0) } ?? ""), Fmt.duration(work),
                          s.focus.map { "focus \($0)/5" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    if let r = s.reflection?.nilIfBlank { Text("“\(r)”").font(.callout).italic().foregroundStyle(.secondary) }
                }
            }
        case .tag:
            if let tag = model.tags.tag(topic.ref) {
                let today = seconds(tag, in: model.clock.interval(forDay: day))
                let week = seconds(tag, in: DateInterval(start: model.clock.interval(forDay: model.clock.addingDays(-6, to: day)).start,
                                                         end: model.clock.interval(forDay: day).end))
                Text("\(Fmt.duration(today)) today · \(Fmt.duration(week)) this week")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        case .goal:
            if let id = topic.ref, let g = model.store.goal(id) {
                let p = model.store.progress(of: g)
                let status = GoalFormat.status(g, p)
                HStack {
                    Circle().fill(status.1).frame(width: 8, height: 8)
                    Text(status.0).font(.caption)
                    Spacer()
                    Text(GoalFormat.progress(g, p)).font(.caption).foregroundStyle(.secondary)
                }
            }
        case .task:
            if let id = topic.ref, let task = model.store.tasks(dayKey: key).first(where: { $0.id == id }) {
                Toggle(task.isDone ? "Done" : "Not done yet", isOn: Binding(get: { task.isDone },
                                                                           set: { try? model.store.setDone(id, $0) }))
                    .toggleStyle(.checkbox).font(.caption)
            }
        case .prompt, .custom:
            EmptyView()
        }
    }

    private func seconds(_ tag: Tag, in interval: DateInterval) -> TimeInterval {
        let a = model.store.activity(in: interval)
        let ids = GoalMath.expand([tag.id], tags: model.tags)
        let sessions = Set(a.sessions.filter { !Set($0.allTagIDs).isDisjoint(with: ids) }.map(\.id))
        return a.segments.filter { $0.kind.isWork && sessions.contains($0.sessionID) }.reduce(0) { total, seg in
            let s = max(seg.start, interval.start), e = min(seg.end ?? Date(), interval.end)
            return total + max(0, e.timeIntervalSince(s))
        }
    }
}

/// Everything you can put on the page. Drag onto the page (or onto a card to put it before it), or click to add.
private struct JournalPalette: View {
    let model: AppModel
    let day: Date
    let key: String
    let entry: JournalEntry
    let items: [PageItem]
    var add: (String) -> Bool
    @State private var custom = ""

    var body: some View {
        let onPage = Set(items)
        let usedRefs = Set(entry.topics.compactMap(\.ref))
        let usedTitles = Set(entry.topics.map(\.title))
        let tags = model.tags
        let sessions = model.store.activity(in: model.clock.interval(forDay: day)).sessions
            .filter { $0.outcome != .abandoned }.sorted { $0.start < $1.start }
        let goals = model.store.goals().filter { $0.status == .active }
        let tasks = model.store.tasks(dayKey: key).filter { $0.parentID == nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add").font(.title3.weight(.semibold))
                    Text("Drag onto the page or click").font(.caption).foregroundStyle(.secondary)
                }
                section("Your topic") {
                    HStack {
                        TextField("Anything…", text: $custom).textFieldStyle(.roundedBorder).onSubmit(addCustom)
                        Button(action: addCustom) { Image(systemName: "plus") }.disabled(custom.nilIfBlank == nil)
                    }
                }
                let tiles = JournalTile.allCases.filter { !onPage.contains(.tile($0)) }
                if !tiles.isEmpty {
                    section("Write") {
                        FlowLayout(spacing: 6) {
                            ForEach(tiles) { t in chip(t.title, icon: t.icon, payload: "add:tile:" + t.rawValue) }
                        }
                    }
                }
                if !sessions.isEmpty {
                    section("Blocks") {
                        ForEach(sessions.filter { !usedRefs.contains($0.id) }) { s in
                            let tag = tags.tag(s.primaryTagID)
                            row(Fmt.time(s.start) + "  " + (s.intention.nilIfBlank ?? tag?.name ?? "Focus block"),
                                color: tag.map { Color(hex: $0.colorHex) }, icon: "timer", payload: "add:session:" + s.id.uuidString)
                        }
                    }
                }
                if !tasks.isEmpty {
                    section("To-dos") {
                        ForEach(tasks.filter { !usedRefs.contains($0.id) }) { t in
                            row(t.title, color: nil, icon: t.isDone ? "checkmark.circle" : "circle", payload: "add:task:" + t.id.uuidString)
                        }
                    }
                }
                section("Tags") {
                    FlowLayout(spacing: 6) {
                        ForEach(tags.filter { !$0.archived && !usedRefs.contains($0.id) }) { t in
                            chip(t.name, color: Color(hex: t.colorHex), payload: "add:tag:" + t.id.uuidString)
                        }
                    }
                }
                if !goals.isEmpty {
                    section("Goals") {
                        ForEach(goals.filter { !usedRefs.contains($0.id) }) { g in
                            row(g.title, color: nil, icon: "flag", payload: "add:goal:" + g.id.uuidString)
                        }
                    }
                }
                section("Prompts") {
                    ForEach(model.settings.journalPrompts.filter { !usedTitles.contains($0) }, id: \.self) { p in
                        row(p, color: nil, icon: "questionmark.bubble", payload: "add:prompt:" + p, lines: 3)
                    }
                }
            }
            .padding(14)
        }
        .background(Color.primary.opacity(0.03))
    }

    private func addCustom() {
        guard let title = custom.nilIfBlank else { return }
        if add("add:custom:" + title) { custom = "" }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content()
        }
    }

    private func chip(_ title: String, icon: String? = nil, color: Color? = nil, payload: String) -> some View {
        HStack(spacing: 5) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) }
            if let icon { Image(systemName: icon).font(.caption) }
            Text(title).lineLimit(1)
        }
        .font(.callout)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Color.secondary.opacity(0.14), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { _ = add(payload) }
        .draggable(payload) { Text(title).padding(6).background(.regularMaterial, in: Capsule()) }
        .help("Drag onto the page, or click to add")
    }

    private func row(_ title: String, color: Color?, icon: String, payload: String, lines: Int = 1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) } else {
                Image(systemName: icon).font(.caption).foregroundStyle(.secondary)
            }
            Text(title).font(.callout).lineLimit(lines).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture { _ = add(payload) }
        .draggable(payload) { Text(title).lineLimit(2).frame(maxWidth: 240).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7)) }
        .help("Drag onto the page, or click to add")
    }
}

/// Finished sessions grouped by tag, the day's notes, and anything else.
private struct DoneTile: View {
    let model: AppModel
    let day: Date
    let key: String
    @Binding var extra: String

    var body: some View {
        let activity = model.store.activity(in: model.clock.interval(forDay: day))
        let tags = model.tags
        let groups = JournalDraft.doneGroups(sessions: activity.sessions, segments: activity.segments, tags: tags, now: Date())
        let notes = model.store.notes(dayKey: key)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(groups) { g in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TagLabel(tag: tags.tag(g.tagID)).font(.body.weight(.semibold))
                        Text(Fmt.duration(g.seconds)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    ForEach(g.items) { item in
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: item.intentionDone == true ? "checkmark.circle.fill"
                                  : item.outcome == .endedEarly ? "circle.lefthalf.filled" : "circle")
                                .foregroundStyle(item.intentionDone == true ? .green : .secondary)
                            Text(item.title)
                            Spacer()
                            Text("\(Fmt.time(item.start)) · \(Fmt.duration(item.seconds))")
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
            ForEach(notes) { n in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "note.text").foregroundStyle(.secondary).font(.caption)
                    Text(Fmt.time(n.at)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Text(Markdown.render(n.body))
                }
            }
            TextEditorField(placeholder: "Anything else", text: $extra)
        }
    }
}

/// #tag mentions in the entry, with that day's time on each.
private struct MentionsTile: View {
    let model: AppModel
    let day: Date
    let text: String

    var body: some View {
        let tags = model.tags
        let activity = model.store.activity(in: model.clock.interval(forDay: day))
        let mentioned = JournalDraft.mentionedTags(in: text, tags: tags)
        if mentioned.isEmpty {
            Text("Write #TagName in any tile").foregroundStyle(.secondary).font(.callout)
        }
        ForEach(mentioned) { t in
            let set = GoalMath.expand([t.id], tags: tags)
            let seconds = activity.segments.filter { seg in
                seg.kind.isWork && activity.sessions.first { $0.id == seg.sessionID }?.primaryTagID.map(set.contains) == true
            }.reduce(0) { $0 + $1.duration(now: Date()) }
            Button {
                model.todayDay = day
                model.section = .today
            } label: {
                HStack {
                    TagLabel(tag: t)
                    Spacer()
                    Text(Fmt.duration(seconds)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .help("Show the day's blocks")
        }
    }
}

/// A multi-line editor with a placeholder.
struct TextEditorField: View {
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 60

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(minHeight: minHeight)
            .cardBackground(0.4, cornerRadius: 8)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
                }
            }
    }
}

/// Tomorrow's first block: tag, time, intention. Pre-fills the next morning's quick start.
struct FirstBlockEditor: View {
    let model: AppModel
    @Binding var block: PlannedFirstBlock?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tomorrow's first block").font(.headline)
            HStack {
                TagPicker(title: "Tag", tags: model.tags, selection: Binding(
                    get: { block?.tagID }, set: { v in edit { $0.tagID = v } }))
                    .frame(maxWidth: 240)
                Picker("At", selection: Binding(get: { block?.startMinutes ?? -1 }, set: { v in edit { $0.startMinutes = v < 0 ? nil : v } })) {
                    Text("Any time").tag(-1)
                    ForEach(Array(stride(from: 5 * 60, through: 14 * 60, by: 15)), id: \.self) { m in
                        Text(String(format: "%d:%02d", m / 60, m % 60)).tag(m)
                    }
                }
                .frame(maxWidth: 160)
            }
            TextField("What will be true at the end of it?", text: Binding(
                get: { block?.intention ?? "" }, set: { v in edit { $0.intention = v } }))
                .textFieldStyle(.roundedBorder)
        }
    }

    private func edit(_ change: (inout PlannedFirstBlock) -> Void) {
        var b = block ?? PlannedFirstBlock()
        change(&b)
        block = b
    }
}

/// Images and PDFs attached to the day.
struct AttachmentsView: View {
    let model: AppModel
    let dayKey: String

    var body: some View {
        let _ = model.store.revision
        let items = model.store.attachments(dayKey: dayKey)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Attachments").font(.headline)
                Spacer()
                Button("Add…", action: add)
            }
            if items.isEmpty {
                Text("Drop images or PDFs here.").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(items) { a in
                        let url = Store.attachmentsDirectory.appendingPathComponent(a.filename)
                        VStack(spacing: 4) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path).thumbnail(url))
                                .resizable().scaledToFit().frame(width: 90, height: 90)
                            Text(a.displayName).font(.caption).lineLimit(1).frame(width: 100)
                        }
                        .onTapGesture { NSWorkspace.shared.open(url) }
                        .contextMenu { Button("Remove", role: .destructive) { try? model.store.deleteAttachment(a) } }
                    }
                }
            }
        }
        .padding(10)
        .cardBackground(0.25, cornerRadius: 10)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in _ = try? model.store.attach(file: url, dayKey: dayKey) }
                }
            }
            return true
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { _ = try? model.store.attach(file: url, dayKey: dayKey) }
    }
}

extension NSImage {
    /// The file's own image when it is one, else the Finder icon.
    func thumbnail(_ url: URL) -> NSImage { NSImage(contentsOf: url) ?? self }
}

/// The same date in earlier months and years.
struct OnThisDay: View {
    let model: AppModel
    let day: Date

    var body: some View {
        let cal = model.clock.calendar
        let earlier: [(Date, JournalEntry)] = (1...24).compactMap { back in
            guard let d = cal.date(byAdding: .month, value: -back, to: day) else { return nil }
            let key = model.clock.dayKey(for: model.clock.interval(forDay: d).start)
            return model.store.journalEntry(dayKey: key).flatMap { $0.isEmpty ? nil : (d, $0) }
        }
        if !earlier.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("On this day").font(.headline)
                ForEach(earlier, id: \.0) { d, e in
                    Button {
                        model.journalDay = d
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.formatted(.dateTime.day().month(.wide).year())).font(.subheadline.weight(.semibold))
                            Text(e.wins.nilIfBlank ?? e.morningIntention.nilIfBlank ?? e.body).lineLimit(2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// J-02: review today, reflect, plan tomorrow's first block.
struct ShutdownRitualView: View {
    let model: AppModel
    @Binding var entry: JournalEntry
    let day: Date
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0

    var body: some View {
        let clock = model.clock
        let interval = clock.interval(forDay: day)
        let a = model.store.activity(in: interval)
        let settings = model.settings
        let window = clock.workingWindow(forDay: day, settings: settings)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(["1 · Review today", "2 · Reflect", "3 · Plan tomorrow"][step]).font(.title2.weight(.semibold))
                Spacer()
                Text("Shutdown").foregroundStyle(.secondary)
            }
            switch step {
            case 0:
                let sum = Metrics.summary(interval: interval, workingWindow: window, sessions: a.sessions, segments: a.segments,
                                          interruptions: a.interruptions, settings: settings, now: Date())
                StatGrid(summary: sum)
                DayTimelineView(blocks: DayTimeline.blocks(range: window, blockMinutes: settings.blockMinutes,
                                                           sessions: a.sessions, segments: a.segments,
                                                           interruptions: a.interruptions, notes: [], now: Date()),
                                tags: model.tags, onSelect: { _ in }, onCreate: { _, _ in })
            case 1:
                TextEditorField(placeholder: "Wins: one small win, however minor", text: $entry.wins)
                TextEditorField(placeholder: "Blockers: what got in the way?", text: $entry.blockers)
                RatingPicker(title: "Energy", value: $entry.energy)
                RatingPicker(title: "Mood", value: $entry.mood)
            default:
                ForEach(0..<3, id: \.self) { i in
                    TextField("Tomorrow's top \(i + 1)", text: $entry.tomorrowTop3[i]).textFieldStyle(.roundedBorder)
                }
                FirstBlockEditor(model: model, block: $entry.firstBlock)
            }
            Spacer(minLength: 0)
            HStack {
                if step > 0 { Button("Back") { step -= 1 } }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(step < 2 ? "Next" : "Done for today") {
                    if step < 2 { step += 1 } else { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 760, height: 560)
    }
}

/// J-05, A-10 and G-08: the week's numbers, three prompts and a keep/adjust/drop check-in per goal.
struct WeeklyReviewView: View {
    let model: AppModel
    let day: Date
    @State private var review = Review(periodKey: "")
    @State private var loaded = ""

    var body: some View {
        let clock = model.clock
        let probe = Goal(title: "", period: .week)
        let week = GoalMath.periodInterval(probe, containing: clock.interval(forDay: day).start.addingTimeInterval(3600),
                                           clock: clock, weekStartsOn: model.settings.weekStartsOn)
        let key = clock.dayKey(for: week.start)
        VStack(alignment: .leading, spacing: 14) {
            Text("Weekly review").font(.title2.weight(.semibold))
            WeeklyReportView(model: model, date: day)
            Text("What moved forward this week?").font(.headline)
            TextEditorField(placeholder: "", text: $review.moved)
            Text("What got in the way?").font(.headline)
            TextEditorField(placeholder: "", text: $review.gotInTheWay)
            Text("One change for next week").font(.headline)
            TextEditorField(placeholder: "", text: $review.oneChange)
            GoalCheckInList(model: model)
        }
        .padding(16)
        .cardBackground(0.25, cornerRadius: 12)
        .task(id: key) {
            loaded = ""
            review = model.store.review(periodKey: key) ?? Review(periodKey: key)
            loaded = key
        }
        .onChange(of: review) { _, new in
            guard new.periodKey == loaded, !loaded.isEmpty else { return }
            var r = new
            r.updatedAt = Date()
            try? model.store.save(r)
        }
    }
}

struct GoalCheckInList: View {
    let model: AppModel
    @State private var notes: [UUID: String] = [:]

    var body: some View {
        let _ = model.store.revision
        let goals = model.store.goals().filter { $0.status == .active || $0.status == .paused }
        if !goals.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Goal check-in").font(.headline)
                Text("Keep, adjust or drop").font(.caption).foregroundStyle(.secondary)
                ForEach(goals) { g in
                    let p = model.store.progress(of: g)
                    let last = model.store.checkIns(goal: g.id).last
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Circle().fill(p.onPace ? .green : .red).frame(width: 8, height: 8)
                            Text(g.title).font(.body.weight(.semibold))
                            Text(GoalFormat.progress(g, p)).foregroundStyle(.secondary)
                            Spacer()
                            if let last { Text("Last: \(last.decision.rawValue), \(last.at.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary) }
                        }
                        if !g.ifThenPlan.isEmpty { Text("“\(g.ifThenPlan)”").font(.callout).italic().foregroundStyle(.secondary) }
                        HStack {
                            TextField("Note", text: Binding(get: { notes[g.id] ?? "" }, set: { notes[g.id] = $0 }))
                                .textFieldStyle(.roundedBorder)
                            Button("Keep") { checkIn(g, .keep) }
                            Button("Adjust…") {
                                checkIn(g, .adjust)
                                model.section = .goals
                            }
                            Button("Drop", role: .destructive) { checkIn(g, .drop) }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func checkIn(_ g: Goal, _ d: CheckInDecision) {
        try? model.store.checkIn(g.id, decision: d, note: notes[g.id] ?? "")
        notes[g.id] = nil
        model.remindersChanged()
    }
}

/// Non-AI monthly digest: wins, recurring blockers and themes, each linked to its entry.
struct MonthlyDigestView: View {
    let model: AppModel
    let month: Date
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let cal = model.clock.calendar
        let range = cal.dateInterval(of: .month, for: month)!
        let entries = model.store.journalEntries(fromKey: model.clock.dayKey(for: range.start.addingTimeInterval(12 * 3600)),
                                                 toKey: model.clock.dayKey(for: range.end.addingTimeInterval(-12 * 3600)))
            .filter { !$0.isEmpty }
        let tags = model.tags
        let words = Digest.recurringWords(entries.map(\.blockers))
        let themes = Dictionary(grouping: entries.flatMap { e in JournalDraft.mentionedTags(in: e.fullText, tags: tags).map { ($0, e.dayKey) } },
                                by: { $0.0.id })
        let moods = entries.compactMap(\.mood), energies = entries.compactMap(\.energy)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Digest · \(month.formatted(.dateTime.month(.wide).year()))").font(.title2.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            List {
                Section("Overview") {
                    Text("\(entries.count) days journaled"
                         + (moods.isEmpty ? "" : String(format: " · mood %.1f", Double(moods.reduce(0, +)) / Double(moods.count)))
                         + (energies.isEmpty ? "" : String(format: " · energy %.1f", Double(energies.reduce(0, +)) / Double(energies.count))))
                }
                Section("Recurring blockers") {
                    if words.isEmpty { Text("Not enough written yet.").foregroundStyle(.secondary) }
                    ForEach(words, id: \.word) { w in
                        HStack {
                            Text(w.word).font(.body.weight(.semibold))
                            Text("\(w.days.count) days").foregroundStyle(.secondary)
                            Spacer()
                            ForEach(w.days.prefix(4), id: \.self) { link($0) }
                        }
                    }
                }
                Section("Themes") {
                    ForEach(Array(themes.values), id: \.first!.0.id) { group in
                        HStack {
                            TagLabel(tag: group.first!.0)
                            Text("\(group.count) mentions").foregroundStyle(.secondary)
                            Spacer()
                            ForEach(Array(Set(group.map(\.1))).sorted().prefix(4), id: \.self) { link($0) }
                        }
                    }
                }
                Section("Wins") {
                    ForEach(entries.filter { !$0.wins.isEmpty }) { e in
                        HStack(alignment: .top) {
                            link(e.dayKey)
                            Text(e.wins)
                        }
                    }
                }
            }
        }
        .frame(width: 680, height: 620)
    }

    private func link(_ key: String) -> some View {
        Button(String(key.suffix(5))) {
            model.journalDay = model.clock.date(forKey: key)
            dismiss()
        }
        .buttonStyle(.link)
    }
}

enum Digest {
    static let stopWords: Set<String> = ["the", "a", "an", "and", "or", "to", "of", "in", "on", "for", "with", "my", "i", "it",
                                         "was", "is", "too", "at", "be", "got", "get", "that", "this", "me", "from", "so", "but",
                                         "not", "no", "did", "didn't", "had", "have", "by", "up", "out", "about", "much", "very"]

    /// Words that appear in blockers on 2+ days.
    static func recurringWords(_ texts: [String]) -> [(word: String, days: [String])] {
        var days: [String: [Int]] = [:]
        for (i, t) in texts.enumerated() {
            let words = Set(t.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init))
            for w in words where w.count > 2 && !stopWords.contains(w) { days[w, default: []].append(i) }
        }
        return days.filter { $0.value.count >= 2 }.sorted { $0.value.count > $1.value.count }.prefix(8)
            .map { (word: $0.key, days: $0.value.map { "\($0)" }) }
    }
}

/// [[links]] and markdown.
enum Markdown {
    static func render(_ text: String) -> AttributedString {
        let linked = text.replacing(/\[\[([^\]]+)\]\]/) { m in
            let target = String(m.output.1)
            let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? target
            return "[\(target)](ascension://open/\(encoded))"
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(text)
    }
}

extension AppModel {
    /// Follows an ascension://open/<target> link: a day, a goal, or else a search.
    func follow(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "ascension" else { return .systemAction }
        let target = url.pathComponents.dropFirst().joined(separator: "/").removingPercentEncoding ?? ""
        if let d = clock.date(forKey: target) {
            journalDay = d
            section = .journal
        } else if store.goals().contains(where: { $0.title.lowercased() == target.lowercased() }) {
            section = .goals
        } else {
            searchQuery = target
            section = .search
        }
        return .handled
    }
}
