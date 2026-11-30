import AscensionCore
import SwiftUI

/// Tasks, planned blocks and planned-vs-actual for a day.
struct PlanView: View {
    let model: AppModel
    @State private var day: Date?
    @State private var editingBlock: PlannedBlock?
    @State private var events: [CalendarEvent] = []

    var body: some View {
        let _ = model.store.revision
        let clock = model.clock
        let today = clock.dayDate(for: model.minute)
        let dayDate = day ?? today
        let key = clock.dayKey(for: clock.interval(forDay: dayDate).start)
        let planned = model.store.plannedBlocks(dayKey: key)
        let tags = model.tags

        ResponsiveScroll(minWidth: 480) {
            VStack(alignment: .leading, spacing: 18) {
                AdaptiveStack(threshold: 700, spacing: 10) {
                    Text(dayDate == today ? "Today" : dayDate == clock.addingDays(1, to: today) ? "Tomorrow"
                         : dayDate.formatted(.dateTime.weekday(.wide).day().month()))
                        .font(.largeTitle.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ControlGroup {
                        Button { day = clock.addingDays(-1, to: dayDate) } label: { Image(systemName: "chevron.left") }
                        Button("Today") { day = nil }
                        Button("Tomorrow") { day = clock.addingDays(1, to: today) }
                        Button { day = clock.addingDays(1, to: dayDate) } label: { Image(systemName: "chevron.right") }
                    }
                    .fixedSize()
                }
                AdaptiveStack(threshold: 1000, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        GroupBox {
                            ChecklistView(model: model, scope: .day(key),
                                          title: dayDate == today ? "Today's checklist" : "Checklist",
                                          showCarryOver: dayDate == today)
                                .padding(8)
                        }
                        GroupBox {
                            ChecklistView(model: model, scope: .backlog, title: "Backlog", addPrompt: "Add to the backlog")
                                .padding(8)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 12) {
                        GroupBox { CalendarSourcesCard(model: model) }
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Planned blocks").font(.headline)
                                    Spacer()
                                    Button {
                                        let start = max(Date(), clock.workingWindow(forDay: dayDate, settings: model.settings).start)
                                        let rounded = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 900).rounded(.up) * 900)
                                        editingBlock = PlannedBlock(dayKey: key, start: rounded, end: rounded.addingTimeInterval(3000),
                                                                    tagID: model.settings.lastTagID)
                                    } label: { Label("Plan a block", systemImage: "plus") }
                                }
                                if planned.isEmpty {
                                    Text("Nothing planned").foregroundStyle(.secondary)
                                }
                                ForEach(planned) { p in
                                    Button { editingBlock = p } label: {
                                        HStack {
                                            Text("\(Fmt.time(p.start))–\(Fmt.time(p.end))").monospacedDigit().frame(width: 130, alignment: .leading)
                                            TagLabel(tag: tags.tag(p.tagID))
                                            Text(p.intention).lineLimit(1).foregroundStyle(.secondary)
                                            Spacer()
                                            if p.calendarEventID != nil { Image(systemName: "calendar").foregroundStyle(.secondary) }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                if !events.isEmpty {
                                    Divider()
                                    CalendarEventsList(events: events, planned: planned) { plan($0, key: key) }
                                }
                            }
                            .padding(8)
                        }
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Planned vs actual").font(.headline)
                                PlanVsActualColumns(model: model, day: dayDate, planned: planned, events: events)
                            }
                            .padding(8)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(24)
        }
        .sheet(item: $editingBlock) { b in PlannedBlockEditor(model: model, block: b) }
        .task(id: "\(key)|\(model.settings.calendarImportIDs)|\(model.settings.icalFeeds)") {
            events = await model.calendar.dayEvents(in: model.clock.interval(forDay: dayDate), settings: model.settings)
        }
    }


    /// Turns calendar events into planned blocks, guessing each one's tag from its title.
    private func plan(_ events: [CalendarEvent], key: String) {
        for e in events {
            let tag = Planning.suggestTags(now: e.start, tags: model.tags, recentSessions: [], eventTitle: e.title,
                                           frontAppTagHistory: [:]).first?.tagID
            try? model.store.save(PlannedBlock(dayKey: key, start: e.start, end: e.end, tagID: tag,
                                               intention: e.title, calendarEventID: e.id))
        }
    }
}

/// Plan a block: tags, intention, start and end on wheels, optional task and estimate.
struct PlannedBlockEditor: View {
    let model: AppModel
    @State var block: PlannedBlock
    @Environment(\.dismiss) private var dismiss
    @State private var times: [Date] = []
    @State private var tagIDs: [UUID] = []

    private var exists: Bool { model.store.plannedBlocks(dayKey: block.dayKey).contains { $0.id == block.id } }

    var body: some View {
        let tasks = model.store.tasks(dayKey: block.dayKey).filter { !$0.isDone && $0.parentID == nil }
        let length = block.end.timeIntervalSince(block.start)
        VStack(alignment: .leading, spacing: 14) {
            Text(exists ? "Planned block" : "Plan a block").font(.headline)
            TagBar(model: model, selection: $tagIDs)
            TextField("Intention", text: $block.intention).textFieldStyle(.roundedBorder)
            HStack(spacing: 16) {
                timeColumn("Start", $block.start)
                VStack(spacing: 2) {
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(length > 0 ? Fmt.duration(length) : "–").font(.title3.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(length > 0 ? Color.primary : Color.red)
                }
                .frame(maxWidth: .infinity)
                timeColumn("End", $block.end)
            }
            if !tasks.isEmpty {
                Picker("Task", selection: $block.taskID) {
                    Text("None").tag(UUID?.none)
                    ForEach(tasks) { Text($0.title).tag(Optional($0.id)) }
                }
                .fixedSize()
            }
            HStack {
                if exists {
                    Button(role: .destructive) { try? model.store.deletePlannedBlock(block.id); dismiss() } label: { Image(systemName: "trash") }
                        .help("Delete")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(exists ? "Save" : "Plan") {
                    block.tagID = tagIDs.first
                    block.dayKey = model.clock.dayKey(for: block.start)
                    try? model.store.save(block)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(block.end <= block.start)
            }
        }
        .padding(20)
        .frame(width: 460)
        .oceanThemed(model.settings, density: .compact)
        .onAppear {
            tagIDs = block.tagID.map { [$0] } ?? []
            times = SessionEditor.timeSteps(around: block.start, keeping: [block.start, block.end], clock: model.clock)
        }
    }

    private func timeColumn(_ title: String, _ value: Binding<Date>) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ValueWheel(values: times, selection: value, visibleRows: 5, accessibilityName: "\(title) time") { Text(Fmt.time($0)) }
                .frame(width: 120)
        }
    }
}

/// A-16: planned and actual side by side on one time axis.
struct PlanVsActualColumns: View {
    let model: AppModel
    let day: Date
    let planned: [PlannedBlock]
    var events: [CalendarEvent] = []

    var body: some View {
        let clock = model.clock
        let window = clock.workingWindow(forDay: day, settings: model.settings)
        let a = model.store.activity(in: window)
        let tags = model.tags
        let sessionByID = Dictionary(uniqueKeysWithValues: a.sessions.map { ($0.id, $0) })
        let stats = Insights.planStats(planned: planned, activity: a, tags: tags, now: Date())
        let hourHeight: CGFloat = 34
        let hours = Int(window.duration / 3600)
        VStack(alignment: .leading, spacing: 6) {
            if let adherence = stats.adherence {
                Text("Plan adherence \(Fmt.percent(adherence))"
                     + (stats.medianStartDelay.map { String(format: " · median start delay %.0f min", $0) } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Text("").frame(width: 44)
                Text("Planned").font(.caption.weight(.semibold)).frame(maxWidth: .infinity)
                Text("Actual").font(.caption.weight(.semibold)).frame(maxWidth: .infinity)
            }
            GeometryReader { geo in
                let colWidth = (geo.size.width - 52) / 2
                let y = { (d: Date) -> CGFloat in CGFloat(d.timeIntervalSince(window.start) / 3600) * hourHeight }
                ZStack(alignment: .topLeading) {
                    ForEach(0...hours, id: \.self) { h in
                        let t = window.start.addingTimeInterval(Double(h) * 3600)
                        Text(t.formatted(.dateTime.hour())).font(.caption2).foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading).offset(y: CGFloat(h) * hourHeight - 6)
                        Rectangle().fill(.secondary.opacity(0.15)).frame(height: 1).offset(x: 48, y: CGFloat(h) * hourHeight)
                    }
                    // Calendar events not yet planned sit faintly behind the plan.
                    let plannedIDs = Set(planned.compactMap(\.calendarEventID))
                    ForEach(events.filter { !plannedIDs.contains($0.id) }) { e in
                        let top = max(0, y(e.start)), bottom = min(CGFloat(hours) * hourHeight, y(e.end))
                        if bottom > top {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(hex: e.colorHex).opacity(0.14))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(hex: e.colorHex).opacity(0.5),
                                                                                       style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                                .overlay(alignment: .topLeading) { Text(e.title).font(.caption2).foregroundStyle(.secondary).padding(3).lineLimit(1) }
                                .frame(width: colWidth - 4, height: bottom - top)
                                .offset(x: 50, y: top)
                        }
                    }
                    ForEach(planned) { p in
                        let top = max(0, y(p.start)), bottom = min(CGFloat(hours) * hourHeight, y(p.end))
                        if bottom > top {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color(hex: tags.tag(p.tagID)?.colorHex ?? "#999999"), lineWidth: 2)
                                .background(Color(hex: tags.tag(p.tagID)?.colorHex ?? "#999999").opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                                // Covers any calendar event underneath so the labels don't overlap.
                                .background(.background, in: RoundedRectangle(cornerRadius: 4))
                                .overlay(alignment: .topLeading) { Text(p.intention.nilIfBlank ?? tags.tag(p.tagID)?.name ?? "").font(.caption2).padding(3).lineLimit(1) }
                                .frame(width: colWidth - 4, height: bottom - top)
                                .offset(x: 50, y: top)
                        }
                    }
                    ForEach(a.segments.filter { $0.kind.isWork }) { seg in
                        if let c = clip(seg, window) {
                            let tag = tags.tag(sessionByID[seg.sessionID]?.primaryTagID)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(hex: tag?.colorHex ?? "#999999").opacity(0.8))
                                .frame(width: colWidth - 4, height: max(2, y(c.1) - y(c.0)))
                                .offset(x: 52 + colWidth, y: y(c.0))
                        }
                    }
                }
            }
            .frame(height: CGFloat(hours) * hourHeight + 4)
        }
    }

    private func clip(_ seg: Segment, _ w: DateInterval) -> (Date, Date)? {
        let s = max(seg.start, w.start), e = min(seg.end ?? Date(), w.end)
        return e > s ? (s, e) : nil
    }
}

struct SearchView: View {
    @Bindable var model: AppModel

    var body: some View {
        let hits = model.store.search(model.searchQuery, includeJournal: !model.settings.journalLock || model.journalLock.isUnlocked)
        ResponsiveScroll(minWidth: 460, vertical: false) {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search notes, intentions, reflections and your journal", text: $model.searchQuery)
                .textFieldStyle(.roundedBorder).font(.title3)
            if model.searchQuery.nilIfBlank != nil, hits.isEmpty {
                Text("No matches.").foregroundStyle(.secondary)
            }
            List(hits) { hit in
                Button { open(hit) } label: {
                    HStack(alignment: .top) {
                        Image(systemName: icon(hit.kind)).foregroundStyle(.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.snippet.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: ""))
                                .lineLimit(2)
                            Text("\(hit.kind) · \(hit.dayKey)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset).seeThrough()
        }
        .padding(24)
        }
    }

    private func icon(_ kind: String) -> String {
        switch kind {
        case "note": "note.text"
        case "session": "timer"
        case "journal": "book.closed"
        default: "calendar.badge.checkmark"
        }
    }

    private func open(_ hit: SearchHit) {
        let day = model.clock.date(forKey: hit.dayKey)
        switch hit.kind {
        case "journal", "review":
            model.journalDay = day
            model.section = .journal
        default:
            model.todayDay = day
            model.section = .today
        }
    }
}
