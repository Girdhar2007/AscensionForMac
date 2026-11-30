import AscensionCore
import Charts
import SwiftUI

enum GoalFormat {
    static func value(_ v: Double, _ kind: GoalKind) -> String {
        switch kind {
        case .time: v < 10 ? String(format: "%.1fh", v) : String(format: "%.0fh", v)
        default: String(format: "%.0f", v)
        }
    }

    /// "5.2h / 12h this week"
    static func progress(_ g: Goal, _ p: GoalProgress) -> String {
        if g.kind == .milestone { return "\(p.milestonesDone)/\(p.milestonesTotal) done" }
        let period = switch g.period {
        case .day: "today"
        case .week: "this week"
        case .month: "this month"
        case .range: "so far"
        }
        let unit = g.kind == .time ? "" : " \(g.kind.unit)"
        return "\(value(p.actual, g.kind)) / \(value(g.target, g.kind))\(unit) \(period)"
    }

    static func status(_ g: Goal, _ p: GoalProgress) -> (String, Color) {
        if g.status == .paused { return ("Paused", .secondary) }
        if g.direction == .ceiling {
            return p.onPace ? (p.nearCap ? ("Near the cap", .orange) : ("Under the cap", .green)) : ("Over the cap", .red)
        }
        if p.reachedStretch { return ("Stretch reached", .purple) }
        if p.reachedTarget { return ("Target reached", .green) }
        if g.kind == .milestone { return p.onPace ? ("On track", .green) : ("\(p.overdueMilestones) overdue", .red) }
        return p.onPace ? ("On pace", .green) : ("Behind pace", .red)
    }

    /// "Needs 2.2h a day for the next 3 days" or the projected finish.
    static func runway(_ g: Goal, _ p: GoalProgress) -> String? {
        guard g.direction == .floor, g.kind != .milestone, !p.reachedTarget else { return nil }
        var parts: [String] = []
        let days = "\(p.remainingDays) day\(p.remainingDays == 1 ? "" : "s")"
        if let r = p.runwayPerDay {
            if g.kind == .time {
                parts.append("Needs \(value(r, g.kind)) a day for the next \(days)")
            } else {
                let left = Int((g.target - p.actual).rounded(.up))
                parts.append("Needs \(left) more \(left == 1 ? String(g.kind.unit.dropLast()) : g.kind.unit) in the next \(days)")
            }
        }
        if let f = p.projectedFinish {
            parts.append("at this rate you'll hit it \(f.formatted(.dateTime.weekday(.abbreviated).day().month()))")
        } else if p.actual > 0 {
            parts.append("at this rate you won't hit it this period")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }
}

struct GoalsView: View {
    let model: AppModel
    @State private var editing: Goal?
    @State private var showInactive = false

    var body: some View {
        let _ = model.store.revision
        let _ = model.minute
        let goals = model.store.goals()
        let visible = goals.filter { showInactive || $0.status == .active || $0.status == .paused }
        let roots = visible.filter { g in g.parentID == nil || !visible.contains { $0.id == g.parentID } }
        ResponsiveScroll(minWidth: 440) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Goals").font(.largeTitle.weight(.semibold))
                    Spacer()
                    Toggle("Show done and dropped", isOn: $showInactive).toggleStyle(.switch).controlSize(.small)
                    Button { editing = Goal(title: "") } label: { Label("New goal", systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                }
                GroupBox {
                    ChecklistView(model: model, scope: .day(model.todayKey), title: "Today's checklist", showCarryOver: true)
                        .padding(8)
                }
                if visible.isEmpty {
                    ContentUnavailableView("No goals yet", systemImage: "flag.checkered",
                                           description: Text("Sessions on a goal's tags count toward it."))
                }
                ForEach(roots) { g in
                    GoalCard(model: model, goal: g, onEdit: { editing = $0 })
                    ForEach(visible.filter { $0.parentID == g.id }) { child in
                        GoalCard(model: model, goal: child, onEdit: { editing = $0 }).padding(.leading, 28)
                    }
                }
            }
            .padding(24)
        }
        .sheet(item: $editing) { g in GoalEditor(model: model, goal: g) }
    }
}

private struct GoalCard: View {
    let model: AppModel
    let goal: Goal
    var onEdit: (Goal) -> Void

    var body: some View {
        let p = model.store.progress(of: goal)
        let (status, color) = GoalFormat.status(goal, p)
        let tags = model.tags
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(goal.title).font(.title3.weight(.semibold))
                Text(status).font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(color.opacity(0.15), in: Capsule()).foregroundStyle(color)
                Spacer()
                ForEach(goal.tagIDs, id: \.self) { TagLabel(tag: tags.tag($0)).font(.caption) }
                Menu {
                    Button("Edit…") { onEdit(goal) }
                    Button(goal.status == .paused ? "Resume" : "Pause (exams, illness, travel)") {
                        try? model.store.setPaused(goal.id, goal.status != .paused)
                        model.remindersChanged()
                    }
                    Button("Add a sub-goal") { onEdit(Goal(parentID: goal.id, title: "", tagIDs: goal.tagIDs)) }
                    Divider()
                    Button("Mark done") { var g = goal; g.status = .done; try? model.store.save(g); model.remindersChanged() }
                    Button("Delete", role: .destructive) { try? model.store.deleteGoal(goal.id); model.remindersChanged() }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            AdaptiveStack(threshold: 780, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(GoalFormat.progress(goal, p)).font(.title2.weight(.semibold)).monospacedDigit()
                    ProgressView(value: p.fraction).tint(color)
                    if goal.kind != .milestone, goal.direction == .floor {
                        Text("Expected by now: \(GoalFormat.value(p.expected, goal.kind))"
                             + (goal.minimum.map { " · minimum \(GoalFormat.value($0, goal.kind))" } ?? "")
                             + (goal.stretch.map { " · stretch \(GoalFormat.value($0, goal.kind))" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let runway = GoalFormat.runway(goal, p) {
                        Text(runway).font(.callout)
                    }
                    if goal.kind == .milestone { MilestoneChecklist(model: model, goal: goal) }
                    // To-dos linked to this goal (added here they go on today's checklist too).
                    ChecklistView(model: model, scope: .goal(goal.id), addPrompt: "Add a to-do for this goal")
                    if !goal.ifThenPlan.isEmpty {
                        Label(goal.ifThenPlan, systemImage: "arrow.turn.down.right").font(.callout).foregroundStyle(.secondary)
                    }
                    if !goal.obstacle.isEmpty {
                        Label("If \(goal.obstacle): \(goal.obstaclePlan)", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    let history = model.store.history(of: goal, periods: 4)
                    if !history.isEmpty {
                        HStack(spacing: 4) {
                            Text("Last \(history.count):").font(.caption).foregroundStyle(.secondary)
                            ForEach(history) { h in
                                Image(systemName: h.met ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(h.met ? .green : .secondary).font(.caption)
                                    .help("\(h.period.start.formatted(date: .abbreviated, time: .omitted)): \(GoalFormat.value(h.actual, goal.kind))")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if goal.kind != .milestone, p.series.count > 1 {
                    PaceChart(points: p.series, target: goal.target, kind: goal.kind, ceiling: goal.direction == .ceiling)
                        .frame(width: 320, height: 130)
                }
            }
        }
        .padding(16)
        .cardBackground(0.35, cornerRadius: 12)
        .opacity(goal.status == .paused ? 0.7 : 1)
    }
}

/// Actual cumulative progress against the pace line.
struct PaceChart: View {
    @Environment(\.themeAccent) private var accent
    let points: [PacePoint]
    let target: Double
    let kind: GoalKind
    let ceiling: Bool

    var body: some View {
        Chart {
            ForEach(points) { p in
                LineMark(x: .value("Day", p.day), y: .value("Pace", p.expected), series: .value("Series", "Pace"))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            ForEach(points.filter { $0.actual != nil }) { p in
                LineMark(x: .value("Day", p.day), y: .value("Actual", p.actual!), series: .value("Series", "Actual"))
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                PointMark(x: .value("Day", p.day), y: .value("Actual", p.actual!)).foregroundStyle(accent).symbolSize(18)
            }
            RuleMark(y: .value("Target", target)).foregroundStyle(ceiling ? .red.opacity(0.5) : .green.opacity(0.5))
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: max(1, points.count / 7))) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
        .accessibilityLabel("Pace chart")
    }
}

private struct MilestoneChecklist: View {
    let model: AppModel
    let goal: Goal

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(goal.milestones) { m in
                HStack {
                    Button {
                        var g = goal
                        if let i = g.milestones.firstIndex(where: { $0.id == m.id }) {
                            g.milestones[i].doneAt = m.doneAt == nil ? Date() : nil
                            try? model.store.save(g)
                        }
                    } label: {
                        Image(systemName: m.doneAt != nil ? "checkmark.square.fill" : "square")
                    }
                    .buttonStyle(.borderless)
                    Text(m.title).strikethrough(m.doneAt != nil)
                    if let due = m.due {
                        Text("due \(due.formatted(.dateTime.day().month()))").font(.caption)
                            .foregroundStyle(m.doneAt == nil && due < Date() ? .red : .secondary)
                    }
                }
            }
        }
    }
}

/// Adding or editing a goal: pick a type, fill in one sentence, done. The rest is under "More options".
struct GoalEditor: View {
    let model: AppModel
    @State var goal: Goal
    @Environment(\.dismiss) private var dismiss
    @State private var titleEdited = false
    @State private var showMore = false
    @State private var newStep = ""
    @State private var newStepDue = Date().addingTimeInterval(7 * 86400)

    private enum Simple: String, CaseIterable, Identifiable {
        case time = "Time", sessions = "Sessions", habit = "Habit", checklist = "Checklist"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .time: "clock"
            case .sessions: "number"
            case .habit: "checkmark.seal"
            case .checklist: "checklist"
            }
        }
    }

    private var simple: Simple {
        switch goal.kind {
        case .time: .time
        case .sessions: .sessions
        case .journal, .habitDays: .habit
        case .milestone: .checklist
        }
    }

    private var isNew: Bool { model.store.goal(goal.id) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ForEach(Simple.allCases) { t in
                    Button { setType(t) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: t.icon).font(.title2)
                            Text(t.rawValue).font(.caption.weight(.medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(simple == t ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(simple == t ? Color.accentColor : .clear, lineWidth: 1.5))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }

            switch simple {
            case .time, .sessions: amountSentence
            case .habit: habitSentence
            case .checklist: checklist
            }

            if simple != .checklist && goal.kind != .journal {
                TagBar(model: model, selection: $goal.tagIDs, noneLabel: "Any tag")
            }

            TextField("Name", text: Binding(get: { goal.title }, set: { goal.title = $0; titleEdited = true }))
                .textFieldStyle(.roundedBorder)

            DisclosureGroup("More options", isExpanded: $showMore) { moreOptions.padding(.top, 8) }

            HStack {
                if !isNew {
                    Button(role: .destructive) {
                        try? model.store.deleteGoal(goal.id)
                        model.remindersChanged()
                        dismiss()
                    } label: { Image(systemName: "trash") }
                    .help("Delete goal")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add goal" : "Save") {
                    if goal.title.nilIfBlank == nil { goal.title = autoTitle }
                    try? model.store.save(goal)
                    model.remindersChanged()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(simple == .checklist && goal.milestones.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .oceanThemed(model.settings, density: .compact)
        .onAppear { titleEdited = !goal.title.isEmpty && goal.title != autoTitle; refreshTitle() }
        .onChange(of: goal) { _, _ in refreshTitle() }
    }

    // MARK: Sentences

    /// "At least [12] hours a [week]" or "At most [1] hour a [day]".
    private var amountSentence: some View {
        let values: [Double] = goal.kind == .time
            ? Array(stride(from: 0.5, through: 12, by: 0.5)) + Array(stride(from: 13.0, through: 80, by: 1))
            : Array(stride(from: 1.0, through: 50, by: 1))
        return HStack(spacing: 12) {
            if goal.kind == .time {
                Picker("", selection: $goal.direction) {
                    Text("At least").tag(GoalDirection.floor)
                    Text("At most").tag(GoalDirection.ceiling)
                }
                .labelsHidden().fixedSize()
            }
            ValueWheel(values: values.contains(goal.target) ? values : (values + [goal.target]).sorted(),
                       selection: $goal.target, accessibilityName: "Target", rowHeight: 34) { v in
                Text(v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v))
            }
            .frame(width: 70)
            Text(goal.kind == .time ? (goal.target == 1 ? "hour" : "hours") : (goal.target == 1 ? "session" : "sessions"))
            periodPicker
        }
        .font(.title3)
    }

    /// "Journal / Show up on [5] days a [week]".
    private var habitSentence: some View {
        HStack(spacing: 12) {
            Picker("", selection: $goal.kind) {
                Text("Journal").tag(GoalKind.journal)
                Text("Show up").tag(GoalKind.habitDays)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text("on")
            ValueWheel(values: Array(stride(from: 1.0, through: goal.period == .month ? 31 : 7, by: 1)),
                       selection: $goal.target, accessibilityName: "Days", rowHeight: 34) { Text("\(Int($0))") }
                .frame(width: 56)
            Text(goal.target == 1 ? "day" : "days")
            Picker("", selection: $goal.period) {
                Text("a week").tag(GoalPeriod.week)
                Text("a month").tag(GoalPeriod.month)
            }
            .labelsHidden().fixedSize()
        }
        .font(.title3)
    }

    private var periodPicker: some View {
        Picker("", selection: $goal.period) {
            Text("a day").tag(GoalPeriod.day)
            Text("a week").tag(GoalPeriod.week)
            Text("a month").tag(GoalPeriod.month)
            Text("by a date").tag(GoalPeriod.range)
        }
        .labelsHidden().fixedSize()
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($goal.milestones) { $m in
                HStack {
                    Image(systemName: m.doneAt == nil ? "circle" : "checkmark.circle.fill").foregroundStyle(.secondary)
                    TextField("Step", text: $m.title).textFieldStyle(.plain)
                    DatePicker("", selection: Binding(get: { m.due ?? Date() }, set: { m.due = $0 }), displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.compact)
                    Button { goal.milestones.removeAll { $0.id == m.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("Add a step and press Return", text: $newStep).textFieldStyle(.roundedBorder).onSubmit(addStep)
                DatePicker("", selection: $newStepDue, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
                Button("Add", action: addStep).disabled(newStep.nilIfBlank == nil)
            }
        }
    }

    @ViewBuilder
    private var moreOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if goal.period == .range || goal.kind == .milestone {
                HStack {
                    DatePicker("From", selection: $goal.start, displayedComponents: .date)
                    DatePicker("to", selection: Binding(get: { goal.due ?? Date().addingTimeInterval(30 * 86400) },
                                                        set: { goal.due = $0 }), displayedComponents: .date)
                }
                .fixedSize()
            }
            if goal.kind != .milestone, goal.direction == .floor {
                HStack {
                    Text("Minimum")
                    TextField("–", value: $goal.minimum, format: .number).frame(width: 50).textFieldStyle(.roundedBorder)
                    Text("Stretch")
                    TextField("–", value: $goal.stretch, format: .number).frame(width: 50).textFieldStyle(.roundedBorder)
                }
            }
            TextField("If-then plan: If it's Tuesday 9am, I start a Study block", text: $goal.ifThenPlan, axis: .vertical)
                .textFieldStyle(.roundedBorder)
            ReminderEditor(reminder: $goal.reminder)
            TextField("Likely obstacle", text: $goal.obstacle).textFieldStyle(.roundedBorder)
            TextField("What you'll do then", text: $goal.obstaclePlan).textFieldStyle(.roundedBorder)
            let others = model.store.goals().filter { $0.id != goal.id && $0.parentID != goal.id }
            if !others.isEmpty {
                Picker("Part of", selection: $goal.parentID) {
                    Text("Nothing").tag(UUID?.none)
                    ForEach(others) { Text($0.title).tag(Optional($0.id)) }
                }
                .fixedSize()
            }
        }
    }

    // MARK: Helpers

    private func setType(_ t: Simple) {
        switch t {
        case .time:
            goal.kind = .time
            if goal.target < 0.5 || goal.target > 80 { goal.target = 10 }
        case .sessions:
            goal.kind = .sessions
            goal.direction = .floor
            goal.target = max(1, min(50, goal.target.rounded()))
        case .habit:
            if goal.kind != .journal && goal.kind != .habitDays { goal.kind = .journal }
            goal.direction = .floor
            if goal.period != .week && goal.period != .month { goal.period = .week }
            goal.target = max(1, min(7, goal.target.rounded()))
        case .checklist:
            goal.kind = .milestone
            if goal.due == nil { goal.due = Date().addingTimeInterval(30 * 86400) }
        }
    }

    private func addStep() {
        guard let t = newStep.nilIfBlank else { return }
        goal.milestones.append(Milestone(title: t, due: newStepDue))
        newStep = ""
    }

    /// "12h a week on Study", "Under 1h a day on Admin", "Journal 5 days a week".
    private var autoTitle: String {
        let tags = model.tags.names(goal.tagIDs)
        let on = tags.isEmpty ? "" : " on \(tags)"
        let per = switch goal.period {
        case .day: " a day"
        case .week: " a week"
        case .month: " a month"
        case .range: ""
        }
        let n = goal.target == goal.target.rounded() ? "\(Int(goal.target))" : String(format: "%.1f", goal.target)
        switch goal.kind {
        case .time: return (goal.direction == .ceiling ? "Under \(n)h" : "\(n)h") + per + on
        case .sessions: return "\(n) sessions" + per + on
        case .journal: return "Journal \(n) days" + per
        case .habitDays: return "Show up \(n) days" + per + on
        case .milestone: return goal.title.nilIfBlank ?? "Checklist"
        }
    }

    private func refreshTitle() {
        guard !titleEdited, goal.kind != .milestone else { return }
        if goal.title != autoTitle { goal.title = autoTitle }
    }
}

/// Weekdays and a time for the if-then cue.
struct ReminderEditor: View {
    @Binding var reminder: GoalReminder?

    var body: some View {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        VStack(alignment: .leading) {
            Toggle("Remind me at the cue time", isOn: Binding(get: { reminder != nil }, set: { on in
                reminder = on ? GoalReminder(weekdays: [2], minutes: 9 * 60) : nil
            }))
            if let r = reminder {
                HStack {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(symbols[d - 1], isOn: Binding(get: { r.weekdays.contains(d) }, set: { on in
                            var n = r
                            if on { n.weekdays.append(d) } else { n.weekdays.removeAll { $0 == d } }
                            reminder = n
                        }))
                        .toggleStyle(.button)
                    }
                    Picker("at", selection: Binding(get: { r.minutes }, set: { var n = r; n.minutes = $0; reminder = n })) {
                        ForEach(Array(stride(from: 5 * 60, through: 23 * 60, by: 15)), id: \.self) { m in
                            Text(String(format: "%d:%02d", m / 60, m % 60)).tag(m)
                        }
                    }
                    .frame(width: 130)
                }
            }
        }
    }
}
