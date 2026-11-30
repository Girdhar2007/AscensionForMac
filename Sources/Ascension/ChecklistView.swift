import AscensionCore
import SwiftUI

/// A to-do list with sub-items, edited in place.
/// Return adds the next item, Tab makes a sub-item, Shift-Tab moves it out,
/// Backspace on an empty item removes it, and drag reorders.
struct ChecklistView: View {
    enum Scope: Equatable {
        case day(String)
        case backlog
        case goal(UUID)
    }

    let model: AppModel
    let scope: Scope
    var title: String?
    /// Offer to bring unfinished items from earlier days into this day.
    var showCarryOver = false
    var addPrompt = "Add a to-do"

    @FocusState private var focused: UUID?
    @FocusState private var addFocused: Bool
    @State private var newTitle = ""
    @State private var showEarlier = false

    private var dayKey: String? {
        switch scope {
        case .day(let k): k
        case .backlog: nil
        case .goal: model.todayKey
        }
    }

    private var goalID: UUID? { if case .goal(let id) = scope { id } else { nil } }

    var body: some View {
        let _ = model.store.revision
        let rows: [ChecklistRow] = switch scope {
        case .day(let k): model.store.checklist(dayKey: k)
        case .backlog: model.store.checklist(dayKey: nil)
        case .goal(let id): model.store.checklist(goalID: id)
        }
        let top = rows.filter { $0.depth == 0 }
        let done = top.filter(\.task.isDone).count
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline)
                    if !top.isEmpty {
                        Text("\(done)/\(top.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                }
                if !top.isEmpty {
                    ProgressView(value: Double(done), total: Double(top.count)).controlSize(.mini)
                }
            }
            if showCarryOver, case .day(let k) = scope { carryOver(before: k) }
            ForEach(rows) { row in
                ChecklistRowView(model: model, row: row, focused: $focused, onNext: { addAfter(row) },
                                 onSub: { addSub(row) }, onRemoveEmpty: { removeEmpty(row, in: rows) })
            }
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(.secondary).frame(width: 18)
                TextField(addPrompt, text: $newTitle)
                    .textFieldStyle(.plain)
                    .focused($addFocused)
                    .onSubmit(addAtEnd)
            }
            .padding(.vertical, 4)
        }
        .onChange(of: focused) { old, _ in
            // Leaving an item you never typed into removes it.
            if let old, let t = model.store.task(old), t.title.trimmingCharacters(in: .whitespaces).isEmpty {
                try? model.store.deleteTask(old)
            }
        }
    }

    @ViewBuilder
    private func carryOver(before key: String) -> some View {
        let earlier = model.store.carriedOver(before: key)
        if !earlier.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button { showEarlier.toggle() } label: {
                        Label("\(earlier.count) unfinished from earlier", systemImage: showEarlier ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Button("Bring to today") { model.attempt { try model.store.moveTasks(earlier.map(\.id), toDay: key) } }
                        .buttonStyle(.borderless)
                }
                .font(.callout)
                if showEarlier {
                    ForEach(earlier) { t in
                        HStack {
                            Text(t.title).foregroundStyle(.secondary)
                            Spacer()
                            Button("Today") { model.attempt { try model.store.moveTasks([t.id], toDay: key) } }
                                .buttonStyle(.borderless).font(.caption)
                        }
                        .padding(.leading, 22)
                    }
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func addAtEnd() {
        guard let t = newTitle.nilIfBlank else { return }
        model.attempt { _ = try model.store.addTask(t, dayKey: dayKey, goalID: goalID) }
        newTitle = ""
        addFocused = true
    }

    private func addAfter(_ row: ChecklistRow) {
        model.attempt {
            let t = try model.store.addTask("", dayKey: row.task.dayKey, parentID: row.task.parentID, after: row.task.id,
                                            goalID: row.task.goalID)
            focused = t.id
        }
    }

    private func addSub(_ row: ChecklistRow) {
        model.attempt {
            let t = try model.store.addTask("", dayKey: row.task.dayKey, parentID: row.task.id)
            focused = t.id
        }
    }

    private func removeEmpty(_ row: ChecklistRow, in rows: [ChecklistRow]) {
        let index = rows.firstIndex { $0.id == row.id } ?? 0
        let previous = index > 0 ? rows[index - 1].id : nil
        model.attempt { try model.store.deleteTask(row.task.id) }
        if let previous { focused = previous } else { addFocused = true }
    }
}

/// One item: tick, title edited in place, details, and hover actions.
private struct ChecklistRowView: View {
    let model: AppModel
    let row: ChecklistRow
    var focused: FocusState<UUID?>.Binding
    var onNext: () -> Void
    var onSub: () -> Void
    var onRemoveEmpty: () -> Void

    @State private var text = ""
    @State private var hovering = false
    @State private var dropTarget = false

    private var task: TaskItem { row.task }

    var body: some View {
        let tags = model.tags
        HStack(spacing: 8) {
            Button {
                model.attempt { try model.store.setDone(task.id, !task.isDone) }
            } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(row.depth == 0 ? .body : .callout)
                    .foregroundStyle(task.isDone ? Color.green : Color.secondary)
            }
            .buttonStyle(.borderless)
            .frame(width: 18)

            if task.isDone {
                // Done items read as done; untick to edit again.
                Text(task.title).font(row.depth == 0 ? .body : .callout).strikethrough().foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
            TextField("To-do", text: $text)
                .textFieldStyle(.plain)
                .font(row.depth == 0 ? .body : .callout)
                .focused(focused, equals: task.id)
                .onSubmit(onNext)
                .onKeyPress(.tab, phases: .down) { press in
                    model.attempt {
                        if press.modifiers.contains(.shift) { try model.store.outdentTask(task.id) }
                        else { try model.store.indentTask(task.id) }
                    }
                    focused.wrappedValue = task.id
                    return .handled
                }
                .onKeyPress(.delete) {
                    guard text.isEmpty else { return .ignored }
                    onRemoveEmpty()
                    return .handled
                }
                .onChange(of: text) { _, new in
                    guard new != task.title else { return }
                    var t = task
                    t.title = new
                    try? model.store.save(t)
                }
            }

            if row.childCount > 0 {
                Text("\(row.doneChildren)/\(row.childCount)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if row.depth == 0, let tag = tags.tag(task.tagID) {
                Image(systemName: tag.icon).foregroundStyle(Color(hex: tag.colorHex)).font(.caption).help(tag.name)
            }
            if let goal = task.goalID.flatMap(model.store.goal) {
                Label(goal.title, systemImage: "flag.fill").labelStyle(.iconOnly).font(.caption).foregroundStyle(.tint)
                    .help("Counts toward \(goal.title)")
            }
            if let p = task.estimatePomodoros { Text("\(p) 🍅").font(.caption).foregroundStyle(.secondary) }

            HStack(spacing: 2) {
                if !task.isDone, row.depth == 0, model.engine.active == nil {
                    Button { model.start(task: task) } label: { Image(systemName: "play.fill") }.help("Start a focus block on this")
                }
                Button(action: onSub) { Image(systemName: "plus") }.help("Add a sub-item")
                menu
            }
            .buttonStyle(.borderless)
            .opacity(hovering || focused.wrappedValue == task.id ? 1 : 0)
        }
        .padding(.vertical, 3)
        .padding(.leading, CGFloat(row.depth) * 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .overlay(alignment: .top) {
            if dropTarget { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
        .draggable(task.id.uuidString) {
            Label(task.title.nilIfBlank ?? "To-do", systemImage: "circle").padding(6).background(.regularMaterial, in: Capsule())
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)), id != task.id else { return false }
            model.attempt { try model.store.moveTask(id, before: task.id) }
            return true
        } isTargeted: { dropTarget = $0 }
        .contextMenu { menuItems }
        .onAppear { text = task.title }
        .onChange(of: task.title) { _, new in if new != text { text = new } }
    }

    private var menu: some View {
        Menu { menuItems } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Add sub-item", action: onSub)
        Button("Make sub-item of the one above") { model.attempt { try model.store.indentTask(task.id) } }
        if task.parentID != nil {
            Button("Move out a level") { model.attempt { try model.store.outdentTask(task.id) } }
        }
        Divider()
        Menu("Tag") {
            Button("None") { update { $0.tagID = nil } }
            ForEach(model.tags.flattened(), id: \.tag.id) { item in
                Button(String(repeating: "   ", count: item.depth) + item.tag.name) { update { $0.tagID = item.tag.id } }
            }
        }
        Menu("Goal") {
            Button("None") { update { $0.goalID = nil } }
            ForEach(model.store.goals().filter { $0.status == .active }) { g in
                Button(g.title) { update { $0.goalID = g.id } }
            }
        }
        Menu("Estimate") {
            Button("None") { update { $0.estimatePomodoros = nil } }
            ForEach(1...8, id: \.self) { n in Button("\(n) 🍅 (\(n * 25) min)") { update { $0.estimatePomodoros = n } } }
        }
        if task.parentID == nil {
            Divider()
            Button("Move to tomorrow") {
                let clock = model.clock
                let base = task.dayKey.flatMap(clock.date(forKey:)) ?? clock.dayDate(for: Date())
                let key = clock.dayKey(for: clock.interval(forDay: clock.addingDays(1, to: base)).start)
                model.attempt { try model.store.moveTasks([task.id], toDay: key) }
            }
            Button(task.dayKey == nil ? "Move to today" : "Move to backlog") {
                model.attempt { try model.store.moveTasks([task.id], toDay: task.dayKey == nil ? model.todayKey : nil) }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { model.attempt { try model.store.deleteTask(task.id) } }
    }

    private func update(_ change: (inout TaskItem) -> Void) {
        var t = task
        change(&t)
        model.attempt { try model.store.save(t) }
    }
}
