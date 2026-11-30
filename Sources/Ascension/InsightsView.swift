import AscensionCore
import Charts
import SwiftUI

struct InsightsView: View {
    let model: AppModel

    init(model: AppModel, tab: Tab = .overview) {
        self.model = model
        _tab = State(initialValue: tab)
    }

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", heatmap = "Heatmap", trends = "Trends", distributions = "Distributions"
        case year = "Year", weekly = "Weekly report", experiments = "Experiments"
        var id: String { rawValue }
    }

    @State private var tab: Tab
    @State private var weeks = 12
    @State private var tagFilter: UUID?
    @State private var drill: DrillDown?

    struct DrillDown: Identifiable {
        let id = UUID()
        var title: String
        var sessions: [Session]
    }

    var body: some View {
        let _ = model.store.revision
        let _ = model.minute
        let clock = model.clock
        let now = Date()
        let end = clock.interval(forDay: clock.dayDate(for: now)).end
        let range = DateInterval(start: end.addingTimeInterval(-Double(weeks * 7) * 86400), end: end)
        let activity = filtered(model.store.activity(in: range))
        ResponsiveScroll(minWidth: 480) {
        VStack(alignment: .leading, spacing: 0) {
            AdaptiveStack(threshold: 1180, spacing: 10) {
                FittingSegmentedPicker(selection: $tab, options: Tab.allCases) { Text($0.rawValue) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                if tab != .year, tab != .weekly, tab != .experiments {
                    HStack {
                    TagPicker(title: "Tag", tags: model.tags.filter { $0.parentID == nil }, selection: $tagFilter, noneLabel: "All tags").frame(width: 200)
                    Picker("Range", selection: $weeks) {
                        Text("4 weeks").tag(4)
                        Text("12 weeks").tag(12)
                        Text("26 weeks").tag(26)
                        Text("52 weeks").tag(52)
                    }
                    .frame(width: 160)
                    }
                }
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)
                VStack(alignment: .leading, spacing: 20) {
                    switch tab {
                    case .overview: overview(activity: activity, range: range)
                    case .heatmap: HeatmapTab(model: model, activity: activity, range: range) { drill = $0 }
                    case .trends: trends(activity: activity, range: range)
                    case .distributions: distributions(activity: activity)
                    case .year: YearView(model: model)
                    case .weekly: WeeklyTab(model: model)
                    case .experiments: ExperimentsTab(model: model)
                    }
                }
                .padding(20)
        }
        }
        .sheet(item: $drill) { d in DrillDownSheet(model: model, drill: d) }
    }

    private func filtered(_ a: Activity) -> Activity {
        guard let tag = tagFilter else { return a }
        let set = GoalMath.expand([tag], tags: model.tags)
        var f = a
        f.sessions = a.sessions.filter { $0.allTagIDs.contains(where: set.contains) }
        let ids = Set(f.sessions.map(\.id))
        f.segments = a.segments.filter { ids.contains($0.sessionID) }
        f.interruptions = a.interruptions.filter { $0.sessionID.map(ids.contains) == true }
        return f
    }

    // MARK: Overview

    @ViewBuilder
    private func overview(activity: Activity, range: DateInterval) -> some View {
        let settings = model.settings
        let clock = model.clock
        let tags = model.tags
        let now = Date()
        let cards = Insights.rules(activity: activity, settings: settings, clock: clock, tags: tags,
                                   estimate: model.store.estimateStats(tagID: tagFilter), now: now)
        let suggestions = Insights.planningSuggestions(activity: activity, tags: tags, calendar: clock.calendar)
        let breaks = Insights.breakStats(activity: activity, clock: clock, now: now)
        let drift = Planning.median(Insights.transitionDrift(activity: activity, settings: settings, clock: clock, now: now))
        let plans = Insights.planStats(planned: model.store.plannedBlocks(overlapping: range), activity: activity, tags: tags, now: now)
        let peak = Insights.peakHours(sessions: activity.sessions, calendar: clock.calendar)
        let sum = Metrics.summary(interval: range, workingWindow: nil, sessions: activity.sessions, segments: activity.segments,
                                  interruptions: activity.interruptions, settings: settings, now: now)

        StatGrid(summary: sum, showsUntracked: false)
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Patterns").font(.headline)
                    Text("correlations, not causes").font(.caption).foregroundStyle(.secondary)
                }
                if cards.isEmpty {
                    Text("Patterns appear after \(settings.insightMinDays) days.")
                        .foregroundStyle(.secondary)
                }
                ForEach(cards) { c in insightRow(c) }
                if !suggestions.isEmpty {
                    Divider()
                    Text("Planning suggestions").font(.headline)
                    ForEach(suggestions) { c in insightRow(c) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
            tile("Peak window", peak.isEmpty ? "–" : peak.prefix(3).map { Insights.hourLabel($0.hour) }.joined(separator: ", "),
                 peak.isEmpty ? "needs 20+ sessions in an hour" : "n = \(peak.prefix(3).reduce(0) { $0 + $1.n })")
            tile("Break balance", Fmt.percent(breaks.ratio), "break ÷ work · \(Fmt.duration(breaks.overtimeMinutes * 60)) overtime")
            tile("Break adherence", Fmt.percent(breaks.adherence), "longest run without a break \(Fmt.duration(breaks.longestRunWithoutBreakMinutes * 60))")
            tile("Transition drift", drift.map { String(format: "%.0f min", $0) } ?? "–", "break's planned end → next start (median)")
            tile("Plan adherence", Fmt.percent(plans.adherence), "share of planned minutes on the planned tag")
            tile("Start delay", plans.medianStartDelay.map { String(format: "%.0f min", $0) } ?? "–", "planned start → session start (median)")
        }
        EstimateTable(model: model)
        ConsistencyTable(model: model)
    }

    private func insightRow(_ c: InsightCard) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "lightbulb").foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).font(.body.weight(.semibold))
                Text(c.detail).foregroundStyle(.secondary)
            }
            Spacer()
            Text("n = \(c.n)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func tile(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .cardBackground(0.5, cornerRadius: 10)
    }

    // MARK: Trends

    @ViewBuilder
    private func trends(activity: Activity, range: DateInterval) -> some View {
        let clock = model.clock
        let tags = model.tags
        let settings = model.settings
        let probe = Goal(title: "", period: .week)
        let weekStarts = stride(from: 0, to: weeks, by: 1).map { i in
            GoalMath.periodInterval(probe, containing: range.end.addingTimeInterval(-Double(i * 7) * 86400 - 3600), clock: clock,
                                    weekStartsOn: settings.weekStartsOn)
        }.reversed()
        let tagHours = Insights.weeklyTagHours(weeks: Array(weekStarts), activity: activity, tags: tags, now: Date())
        let days = (0..<min(weeks * 7, 90)).map { clock.addingDays(-$0, to: clock.dayDate(for: Date())) }.reversed()
        let daily = Insights.dailyStats(days: Array(days), activity: activity, settings: settings, clock: clock, now: Date())
        let names = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name) })
        let used = Array(Set(tagHours.map { $0.tagID.flatMap { names[$0] } ?? "Untagged" })).sorted()
        GroupBox("Hours per tag per week") {
            Chart(tagHours) { row in
                BarMark(x: .value("Week", row.weekStart, unit: .weekOfYear), y: .value("Hours", row.hours))
                    .foregroundStyle(by: .value("Tag", row.tagID.flatMap { names[$0] } ?? "Untagged"))
            }
            .chartForegroundStyleScale(domain: used, range: used.map { n in Color(hex: tags.first { $0.name == n }?.colorHex ?? "#999999") })
            .frame(height: 240).padding(8)
        }
        GroupBox("Deep blocks per day, with 7-day average") {
            Chart(daily) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Deep blocks", d.deepBlocks)).foregroundStyle(.blue.opacity(0.5))
                LineMark(x: .value("Day", d.day, unit: .day), y: .value("7-day avg", d.deepBlocksAvg7)).foregroundStyle(.blue)
            }
            .frame(height: 200).padding(8)
        }
        GroupBox("Focused hours per day, with 7-day average") {
            Chart(daily) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Hours", d.focusSeconds / 3600)).foregroundStyle(.teal.opacity(0.5))
                LineMark(x: .value("Day", d.day, unit: .day), y: .value("7-day avg", d.focusSecondsAvg7 / 3600)).foregroundStyle(.teal)
            }
            .frame(height: 200).padding(8)
        }
    }

    // MARK: Distributions

    @ViewBuilder
    private func distributions(activity: Activity) -> some View {
        let clock = model.clock
        let lengths = Insights.sessionLengths(activity: activity, now: Date())
        let hours = Insights.byHour(sessions: activity.sessions, calendar: clock.calendar).filter { $0.n > 0 }
        let fatigue = Insights.fatigueCurve(activity: activity, clock: clock, now: Date())
        GroupBox("Session length (minutes of focus)") {
            Chart(lengths) { b in BarMark(x: .value("Minutes", b.label), y: .value("Sessions", b.count)) }
                .frame(height: 200).padding(8)
        }
        GroupBox("Completion rate by hour of day") {
            Chart(hours) { h in
                BarMark(x: .value("Hour", Insights.hourLabel(h.hour)), y: .value("Completion", (h.completionRate ?? 0) * 100))
                    .annotation(position: .top) { Text("n=\(h.n)").font(.system(size: 8)).foregroundStyle(.secondary) }
            }
            .chartYAxisLabel("%")
            .chartYScale(domain: 0...100)
            .frame(height: 200).padding(8)
        }
        GroupBox("Fatigue curve: focus against minutes worked since your last break") {
            Chart(fatigue.filter { $0.n > 0 }) { b in
                BarMark(x: .value("Since break", b.label), y: .value("Focus", b.meanFocus ?? 0))
                    .annotation(position: .top) { Text("n=\(b.n)").font(.caption2).foregroundStyle(.secondary) }
            }
            .chartYScale(domain: 0...5)
            .frame(height: 200).padding(8)
        }
    }
}

// MARK: - Heatmap

private struct HeatmapTab: View {
    let model: AppModel
    let activity: Activity
    let range: DateInterval
    var onDrill: (InsightsView.DrillDown) -> Void
    @State private var metric: HeatMetric = .focusMinutes
    @Environment(\.themeAccent) private var accent

    var body: some View {
        let settings = model.settings
        let clock = model.clock
        let cells = Insights.heatmap(metric, range: range, activity: activity, clock: clock,
                                     weekStartsOn: settings.weekStartsOn, now: Date())
        let maxValue = cells.compactMap(\.value).max() ?? 1
        let hours = (0..<24).map { (settings.dayStartHour + $0) % 24 }
        var cal = clock.calendar
        let _ = cal.firstWeekday = settings.weekStartsOn
        let dayNames = (0..<7).map { cal.shortWeekdaySymbols[($0 + settings.weekStartsOn - 1) % 7] }
        VStack(alignment: .leading, spacing: 12) {
            Picker("Colour by", selection: $metric) { ForEach(HeatMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).fixedSize()
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                GridRow {
                    Text("")
                    ForEach(hours, id: \.self) { h in
                        Text(h % 3 == 0 ? Insights.hourLabel(h) : "").font(.system(size: 9)).foregroundStyle(.secondary).fixedSize()
                    }
                }
                ForEach(0..<7, id: \.self) { w in
                    GridRow {
                        Text(dayNames[w]).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                        ForEach(hours, id: \.self) { h in
                            let cell = cells.first { $0.weekday == w && $0.hour == h }!
                            RoundedRectangle(cornerRadius: 3)
                                .fill(color(cell, max: maxValue))
                                .frame(minWidth: 18, minHeight: 26)
                                .help(label(cell, day: dayNames[w]))
                                .accessibilityLabel(label(cell, day: dayNames[w]))
                                .onTapGesture {
                                    let s = Insights.sessions(inCell: cell, range: range, activity: activity, clock: clock,
                                                              weekStartsOn: settings.weekStartsOn, now: Date())
                                    if !s.isEmpty { onDrill(.init(title: label(cell, day: dayNames[w]), sessions: s)) }
                                }
                        }
                    }
                }
            }
            Text(metric == .focusMinutes ? "Average focused minutes per week in each hour. Click a cell for its sessions."
                 : metric == .focusQuality ? "Time-weighted focus rating (1–5). Click a cell for its sessions."
                 : "Share of timer sessions completed, by start hour.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func color(_ c: HeatCell, max: Double) -> Color {
        guard let v = c.value, c.n > 0 else { return .secondary.opacity(0.08) }
        let t: Double = switch metric {
        case .focusMinutes: max > 0 ? v / max : 0
        case .focusQuality: (v - 1) / 4
        case .completionRate: v
        }
        return accent.opacity(0.15 + 0.85 * min(1, Swift.max(0, t)))
    }

    private func label(_ c: HeatCell, day: String) -> String {
        let value: String = switch metric {
        case .focusMinutes: c.value.map { String(format: "%.0f min/week", $0) } ?? "none"
        case .focusQuality: c.value.map { String(format: "focus %.1f", $0) } ?? "no ratings"
        case .completionRate: c.value.map { "\(Int($0 * 100))% completed" } ?? "no sessions"
        }
        return "\(day) \(Insights.hourLabel(c.hour)): \(value), n = \(c.n)"
    }
}

struct DrillDownSheet: View {
    let model: AppModel
    let drill: InsightsView.DrillDown
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Session?

    var body: some View {
        let tags = model.tags
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(drill.title).font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
            List(drill.sessions) { s in
                Button { editing = s } label: {
                    HStack {
                        Text(s.start.formatted(date: .abbreviated, time: .shortened)).monospacedDigit().frame(width: 170, alignment: .leading)
                        TagLabel(tag: tags.tag(s.primaryTagID)).frame(width: 160, alignment: .leading)
                        Text(s.intention).lineLimit(1)
                        Spacer()
                        if let f = s.focus { Text("focus \(f)").foregroundStyle(.secondary) }
                        OutcomeBadge(outcome: s.outcome)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 720, height: 460)
        .sheet(item: $editing) { s in SessionEditor(model: model, session: s, isNew: false) }
    }
}

// MARK: - Tables

private struct EstimateTable: View {
    let model: AppModel

    var body: some View {
        let roots = model.tags.filter { $0.parentID == nil && !$0.archived }
        let rows = roots.map { ($0, model.store.estimateStats(tagID: $0.id)) }.filter { $0.1.samples > 0 }
        if !rows.isEmpty {
            GroupBox("Estimate ratio (actual ÷ estimate, median)") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(rows, id: \.0.id) { tag, s in
                        HStack {
                            TagLabel(tag: tag)
                            Spacer()
                            Text(s.medianRatio.map { String(format: "%.2f×", $0) } ?? "–").monospacedDigit()
                                .foregroundStyle((s.medianRatio ?? 1) > 1.2 ? .orange : .primary)
                            Text("n = \(s.samples)").font(.caption).foregroundStyle(.secondary).frame(width: 50)
                        }
                    }
                }
                .padding(8)
            }
        }
    }
}

private struct ConsistencyTable: View {
    let model: AppModel

    var body: some View {
        let goals = model.store.goals().filter { $0.status == .active && $0.kind != .milestone && $0.period != .range }
        if !goals.isEmpty {
            GroupBox("Consistency: periods that met each goal's minimum (last 28 days)") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(goals) { g in
                        let periods = g.period == .day ? 28 : g.period == .week ? 4 : 1
                        let h = model.store.history(of: g, periods: periods)
                        HStack {
                            Text(g.title)
                            Spacer()
                            Text("\(h.filter(\.met).count) of \(h.count) \(g.period == .day ? "days" : g.period == .week ? "weeks" : "months")")
                                .monospacedDigit()
                        }
                    }
                }
                .padding(8)
            }
        }
    }
}

// MARK: - Year

private struct YearView: View {
    let model: AppModel

    var body: some View {
        let clock = model.clock
        let settings = model.settings
        let today = clock.dayDate(for: Date())
        var cal = clock.calendar
        let _ = cal.firstWeekday = settings.weekStartsOn
        let first = cal.dateInterval(of: .weekOfYear, for: clock.addingDays(-364, to: today))?.start ?? clock.addingDays(-364, to: today)
        let days = stride(from: 0, through: 400, by: 1).map { clock.addingDays($0, to: first) }.filter { $0 <= today }
        let range = DateInterval(start: clock.interval(forDay: first).start, end: clock.interval(forDay: today).end)
        let stats = Insights.dailyStats(days: days, activity: model.store.activity(in: range), settings: settings, clock: clock, now: Date())
        let maxSeconds = max(3600, stats.map(\.focusSeconds).max() ?? 0)
        let columns = stride(from: 0, to: stats.count, by: 7).map { Array(stats[$0..<min($0 + 7, stats.count)]) }
        VStack(alignment: .leading, spacing: 10) {
            Text("Focus minutes per day, last 12 months").font(.headline)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 3) {
                    ForEach(columns.indices, id: \.self) { c in
                        VStack(spacing: 3) {
                            ForEach(columns[c]) { d in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(d.focusSeconds > 0 ? Color.green.opacity(0.2 + 0.8 * d.focusSeconds / maxSeconds) : .secondary.opacity(0.1))
                                    .frame(width: 13, height: 13)
                                    .help("\(d.day.formatted(date: .abbreviated, time: .omitted)): \(Fmt.duration(d.focusSeconds))")
                                    .onTapGesture { model.todayDay = d.day; model.section = .today }
                            }
                        }
                    }
                }
            }
            let total = stats.reduce(0) { $0 + $1.focusSeconds }
            let active = stats.filter { $0.focusSeconds > 0 }.count
            Text("\(Fmt.duration(total)) focused over \(active) days · \(stats.reduce(0) { $0 + $1.deepBlocks }) deep blocks")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Weekly report

private struct WeeklyTab: View {
    let model: AppModel
    @State private var date = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { date = date.addingTimeInterval(-7 * 86400) } label: { Image(systemName: "chevron.left") }
                Button("This week") { date = Date() }
                Button { date = date.addingTimeInterval(7 * 86400) } label: { Image(systemName: "chevron.right") }
                    .disabled(date.addingTimeInterval(7 * 86400) > Date().addingTimeInterval(86400))
            }
            WeeklyReportView(model: model, date: date)
        }
    }
}

/// A-10: hours by tag, deep blocks, goal pace, best and worst day and top interruptions, against the 4-week average.
struct WeeklyReportView: View {
    let model: AppModel
    let date: Date

    var body: some View {
        let r = model.store.weeklyReport(weekContaining: date)
        let tags = model.tags
        VStack(alignment: .leading, spacing: 10) {
            Text("\(model.clock.dayDate(for: r.week.start).formatted(.dateTime.day().month())) – \(model.clock.dayDate(for: r.week.end.addingTimeInterval(-1)).formatted(.dateTime.day().month()))")
                .font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                compare("Focused", String(format: "%.1fh", r.focusHours), r.focusHours, r.avgFocusHours, String(format: "%.1fh", r.avgFocusHours))
                compare("Deep blocks", "\(r.deepBlocks)", Double(r.deepBlocks), r.avgDeepBlocks, String(format: "%.1f", r.avgDeepBlocks))
                compare("Completion", Fmt.percent(r.completionRate), r.completionRate ?? 0, r.avgCompletionRate ?? 0, Fmt.percent(r.avgCompletionRate))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Best / worst day").font(.caption).foregroundStyle(.secondary)
                    Text(r.bestDay.map { "\($0.day.formatted(.dateTime.weekday(.abbreviated))) \(String(format: "%.1fh", $0.hours))" } ?? "–")
                        .font(.title3.weight(.semibold))
                    Text(r.worstDay.map { "worst \($0.day.formatted(.dateTime.weekday(.abbreviated))) \(String(format: "%.1fh", $0.hours))" } ?? "")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .cardBackground(0.5, cornerRadius: 10)
            }
            AdaptiveStack(threshold: 900, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hours by tag").font(.subheadline.weight(.semibold))
                    ForEach(r.hoursByTag, id: \.tagID) { row in
                        HStack { TagLabel(tag: tags.tag(row.tagID)); Spacer(); Text(String(format: "%.1fh", row.hours)).monospacedDigit() }
                    }
                }
                .maxWidth(280, whenWiderThan: 900)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Interruptions").font(.subheadline.weight(.semibold))
                    Text("\(r.selfInterruptions) self · \(r.externalInterruptions) external").foregroundStyle(.secondary)
                    ForEach(r.topInterruptions, id: \.reason) { Text("\($0.reason) × \($0.count)") }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Goals").font(.subheadline.weight(.semibold))
                    ForEach(r.goals, id: \.goal.id) { g in
                        HStack {
                            Circle().fill(g.progress.onPace ? .green : .red).frame(width: 7, height: 7)
                            Text("\(g.goal.title): \(GoalFormat.progress(g.goal, g.progress))")
                        }
                    }
                }
            }
        }
    }

    private func compare(_ title: String, _ value: String, _ v: Double, _ avg: Double, _ avgText: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(value).font(.title3.weight(.semibold)).monospacedDigit()
                if avg > 0 {
                    Image(systemName: v >= avg ? "arrow.up.right" : "arrow.down.right").foregroundStyle(v >= avg ? .green : .orange)
                }
            }
            Text("4-week avg \(avgText)").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .cardBackground(0.5, cornerRadius: 10)
    }
}

// MARK: - Experiments

private struct ExperimentsTab: View {
    let model: AppModel
    @State private var name = "Pomodoro vs Flowtime"
    @State private var presetA = "Pomodoro"
    @State private var presetB = "Flowtime"
    @State private var days = 14

    var body: some View {
        let _ = model.store.revision
        let experiments = model.store.experiments()
        let presets = model.settings.presets
        VStack(alignment: .leading, spacing: 16) {
            Text("Compare two presets, two weeks each.")
                .foregroundStyle(.secondary)
            GroupBox("New experiment") {
                AdaptiveStack(threshold: 1060, spacing: 8) {
                    TextField("Name", text: $name).frame(width: 220)
                    Picker("A", selection: $presetA) { ForEach(presets) { Text($0.name).tag($0.name) } }.frame(width: 160)
                    Picker("then B", selection: $presetB) { ForEach(presets) { Text($0.name).tag($0.name) } }.frame(width: 180)
                    Stepper("\(days) days each", value: $days, in: 3...28)
                    Button("Start") {
                        let e = Experiment(name: name, armA: .init(label: presetA, presetName: presetA),
                                           armB: .init(label: presetB, presetName: presetB),
                                           start: model.clock.interval(forDay: model.clock.dayDate(for: Date())).start, daysPerArm: days)
                        try? model.store.save(e)
                    }
                    .disabled(presetA == presetB || model.store.activeExperiment() != nil)
                }
                .padding(8)
            }
            ForEach(experiments) { e in
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(e.name).font(.headline)
                            Text(e.arm(at: Date(), clock: model.clock).map { "running · arm \($0) today" } ?? (Date() > e.end ? "finished" : e.status.rawValue))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(e.start.formatted(date: .abbreviated, time: .omitted)) – \(e.end.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Delete", role: .destructive) { try? model.store.deleteExperiment(e.id) }.controlSize(.small)
                        }
                        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                            GridRow {
                                Text("Arm").bold(); Text("Sessions").bold(); Text("Completion").bold()
                                Text("Focus").bold(); Text("Energy").bold(); Text("Focus min/day").bold()
                            }
                            ForEach(model.store.experimentResults(e), id: \.label) { r in
                                GridRow {
                                    Text(r.label); Text("\(r.sessions)"); Text(Fmt.percent(r.completionRate))
                                    Text(r.meanFocus.map { String(format: "%.1f", $0) } ?? "–")
                                    Text(r.meanEnergy.map { String(format: "%.1f", $0) } ?? "–")
                                    Text(String(format: "%.0f", r.focusMinutesPerDay))
                                }
                                .monospacedDigit()
                            }
                        }
                        Text("Wait for 10+ sessions per arm.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(8)
                }
            }
        }
    }
}
