import AscensionCore
import SwiftUI

/// The home screen: today's numbers, the day timeline, time by tag, sessions and notes.
struct TodayView: View {
    let model: AppModel
    @State private var fullDay = false
    @State private var editing: EditTarget?
    @State private var planning: PlannedBlock?

    struct EditTarget: Identifiable {
        let id = UUID()
        var session: Session
        var isNew: Bool
    }

    var body: some View {
        let _ = model.store.revision
        let now = model.minute > model.now ? model.minute : model.now
        let clock = model.clock
        let settings = model.settings
        let dayDate = model.todayDay ?? clock.dayDate(for: now)
        let interval = clock.interval(forDay: dayDate)
        let window = clock.workingWindow(forDay: dayDate, settings: settings)
        let sessions = model.store.sessions(overlapping: interval)
        let segments = model.store.segments(overlapping: interval)
        let interruptions = model.store.interruptions(in: interval)
        let notes = model.store.notes(dayKey: clock.dayKey(for: interval.start))
        let tags = model.tags
        let summary = Metrics.summary(interval: interval, workingWindow: window, sessions: sessions, segments: segments,
                                      interruptions: interruptions, settings: settings, now: now)
        let blocks = DayTimeline.blocks(range: fullDay ? interval : window, blockMinutes: settings.blockMinutes,
                                        sessions: sessions, segments: segments, interruptions: interruptions,
                                        notes: notes, now: now, planned: model.store.plannedBlocks(overlapping: interval),
                                        samples: settings.activitySampling ? model.store.samples(in: interval) : [],
                                        frictionPauses: settings.frictionPauses, frictionSwitches: settings.frictionSwitches)

        ResponsiveScroll(minWidth: 440) {
            VStack(alignment: .leading, spacing: 20) {
                header(dayDate: dayDate, today: clock.dayDate(for: now))
                GroupBox {
                    ChecklistView(model: model, scope: .day(clock.dayKey(for: interval.start)),
                                  title: dayDate == clock.dayDate(for: now) ? "Today's checklist" : "Checklist",
                                  showCarryOver: dayDate == clock.dayDate(for: now))
                        .padding(8)
                }
                StatGrid(summary: summary)
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        AdaptiveStack(threshold: 760, spacing: 8) {
                            Text("Day timeline").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                            AdaptiveStack(threshold: 640, spacing: 8) {
                            WorkingHoursButton(model: model).buttonStyle(.bordered).fixedSize()
                            Picker("Range", selection: $fullDay) {
                                Text("Working window").tag(false)
                                Text("24 hours").tag(true)
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                            Picker("Block", selection: Binding(get: { settings.blockMinutes },
                                                               set: { v in model.updateSettings { $0.blockMinutes = v } })) {
                                Text("15 min").tag(15)
                                Text("30 min").tag(30)
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                            }
                        }
                        DayTimelineView(blocks: blocks, tags: tags, onSelect: { block in
                            if let id = block.sessionIDs.first, let s = sessions.first(where: { $0.id == id }) {
                                editing = EditTarget(session: s, isNew: false)
                            } else if block.state == .future || block.isPlanned {
                                // Future (or planned) time: open its plan, or plan a block there.
                                let key = clock.dayKey(for: interval.start)
                                planning = model.store.plannedBlocks(dayKey: key).first { $0.start < block.end && $0.end > block.start }
                                    ?? PlannedBlock(dayKey: key, start: block.start, end: block.start.addingTimeInterval(1800),
                                                    tagID: model.settings.lastTagID)
                            } else {
                                newBlock(block.start, block.end)
                            }
                        }, onCreate: { start, end in
                            // Past time is logged; time still ahead is planned.
                            if start < now {
                                newBlock(start, min(end, now))
                            } else {
                                planning = PlannedBlock(dayKey: clock.dayKey(for: interval.start), start: start, end: end,
                                                        tagID: model.settings.lastTagID)
                            }
                        }, now: now)
                        Text("Click a block to edit · drag over the past to log time, over the future to plan")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(8)
                }
                AdaptiveStack(threshold: 900, spacing: 20) {
                    GroupBox { TagBreakdown(summary: summary, tags: tags).padding(8) }
                        .maxWidth(340, whenWiderThan: 900)
                    GroupBox {
                        SessionList(sessions: sessions, segments: segments, tags: tags, now: now) { s in
                            editing = EditTarget(session: s, isNew: false)
                        }
                        .padding(8)
                    }
                }
                if !notes.isEmpty {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Notes").font(.headline)
                            ForEach(notes) { note in
                                HStack(alignment: .top) {
                                    Text(Fmt.time(note.at)).monospacedDigit().foregroundStyle(.secondary)
                                    Text(note.body)
                                    if note.parked { Text("parked").font(.caption).foregroundStyle(.orange) }
                                    Spacer()
                                    Button { try? model.store.deleteNote(note.id) } label: { Image(systemName: "trash") }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(24)
        }
        .sheet(item: $editing) { target in
            SessionEditor(model: model, session: target.session, isNew: target.isNew)
        }
        .sheet(item: $planning) { p in PlannedBlockEditor(model: model, block: p) }
    }

    private func header(dayDate: Date, today: Date) -> some View {
        AdaptiveStack(threshold: 760, spacing: 10) {
            Text(dayDate.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.largeTitle.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
            ControlGroup {
                Button { model.todayDay = model.clock.addingDays(-1, to: dayDate) } label: { Image(systemName: "chevron.left") }
                Button("Today") { model.todayDay = nil }.disabled(dayDate == today)
                Button { model.todayDay = model.clock.addingDays(1, to: dayDate) } label: { Image(systemName: "chevron.right") }
                    .disabled(dayDate >= today)
            }
            .fixedSize()
            Button {
                let end = min(Date(), model.clock.interval(forDay: dayDate).end)
                newBlock(end.addingTimeInterval(-30 * 60), end)
            } label: {
                Label("Add block", systemImage: "plus")
            }
            }
        }
    }

    private func newBlock(_ start: Date, _ end: Date) {
        guard end > start else { return }
        let s = Session(start: start, end: end, mode: .manual, primaryTagID: model.settings.lastTagID,
                        outcome: .completed, source: .manual)
        editing = EditTarget(session: s, isNew: true)
    }
}

struct StatGrid: View {
    let summary: DaySummary
    /// Untracked time only means something for a single day's working window.
    var showsUntracked = true

    var body: some View {
        let total = summary.selfInterruptions + summary.externalInterruptions
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            StatTile(title: "Focused", value: Fmt.duration(summary.focusSeconds),
                     detail: summary.overtimeSeconds > 60 ? "\(Fmt.duration(summary.overtimeSeconds)) overtime" : nil)
            StatTile(title: "Blocks finished", value: "\(summary.sessionsCompleted)/\(summary.sessionsTotal)",
                     detail: Fmt.percent(summary.completionRate))
            StatTile(title: "Deep blocks", value: "\(summary.deepBlocks)", detail: "deep ratio " + Fmt.percent(summary.deepRatio))
            StatTile(title: "Focus quality", value: summary.focusQuality.map { String(format: "%.1f / 5", $0) } ?? "–",
                     detail: "time-weighted")
            StatTile(title: "Interruptions", value: "\(total)",
                     detail: "\(summary.selfInterruptions) self · \(summary.externalInterruptions) external"
                        + (summary.fragmentation.map { String(format: " · %.1f/h", $0) } ?? ""))
            if showsUntracked {
                StatTile(title: "Untracked", value: Fmt.duration(summary.untrackedSeconds), detail: "in working window")
            }
            StatTile(title: "Breaks", value: Fmt.duration(summary.breakSeconds),
                     detail: summary.focusSeconds > 0 ? "ratio " + Fmt.percent(summary.breakSeconds / summary.focusSeconds) : nil)
        }
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(detail ?? " ").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .cardBackground(0.5, cornerRadius: 10)
        .accessibilityElement(children: .combine)
    }
}

/// Time per top-level tag, with its children underneath.
private struct TagBreakdown: View {
    let summary: DaySummary
    let tags: [Tag]

    var body: some View {
        let total = max(1, summary.focusSeconds)
        var byRoot: [UUID?: TimeInterval] = [:]
        for (id, seconds) in summary.secondsByTag { byRoot[Metrics.rootTagID(id, tags: tags), default: 0] += seconds }
        let roots = byRoot.sorted { $0.value > $1.value }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Time by tag").font(.headline)
            if roots.isEmpty {
                Text("Nothing tracked yet.").foregroundStyle(.secondary)
            }
            ForEach(roots, id: \.key) { root, seconds in
                row(tags.tag(root), seconds: seconds, total: total, indent: false)
                let children = summary.secondsByTag
                    .filter { $0.key != root && Metrics.rootTagID($0.key, tags: tags) == root }
                    .sorted { $0.value > $1.value }
                ForEach(children, id: \.key) { child, s in
                    row(tags.tag(child), seconds: s, total: total, indent: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ tag: Tag?, seconds: TimeInterval, total: TimeInterval, indent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                TagLabel(tag: tag)
                Spacer()
                Text(Fmt.duration(seconds)).monospacedDigit()
            }
            .font(indent ? .callout : .body)
            GeometryReader { geo in
                Capsule().fill(Color(hex: tag?.colorHex ?? "#999999"))
                    .frame(width: geo.size.width * seconds / total)
            }
            .frame(height: 5)
        }
        .padding(.leading, indent ? 18 : 0)
    }
}

private struct SessionList: View {
    let sessions: [Session]
    let segments: [Segment]
    let tags: [Tag]
    let now: Date
    var onSelect: (Session) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sessions").font(.headline)
            if sessions.isEmpty {
                Text("No sessions yet. Press ⌃⌥S to start one.").foregroundStyle(.secondary)
            }
            // Most recent first.
            ForEach(sessions.sorted { $0.start > $1.start }) { s in
                let work = segments.filter { $0.sessionID == s.id && $0.kind.isWork }.reduce(0) { $0 + $1.duration(now: now) }
                let time = Text("\(Fmt.time(s.start))–\(s.end.map(Fmt.time) ?? "now")").monospacedDigit().foregroundStyle(.secondary)
                let title = Text(s.intention.isEmpty ? (s.source == .manual ? "Manual block" : "—") : s.intention).lineLimit(1)
                Button { onSelect(s) } label: {
                    // One line when there's room, two when the window is narrow.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            time.frame(width: 130, alignment: .leading)
                            TagLabel(tag: tags.tag(s.primaryTagID), path: tags.names(s.allTagIDs).nilIfBlank)
                                .lineLimit(1).frame(width: 150, alignment: .leading)
                            title.frame(minWidth: 120, alignment: .leading)
                            Spacer()
                            if let f = s.focus { Text("focus \(f)").font(.caption).foregroundStyle(.secondary) }
                            OutcomeBadge(outcome: s.outcome)
                            Text(Fmt.duration(work)).monospacedDigit().frame(width: 60, alignment: .trailing)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                TagLabel(tag: tags.tag(s.primaryTagID), path: tags.names(s.allTagIDs).nilIfBlank).lineLimit(1)
                                Spacer()
                                OutcomeBadge(outcome: s.outcome)
                                Text(Fmt.duration(work)).monospacedDigit()
                            }
                            HStack {
                                time.font(.caption)
                                title.font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct OutcomeBadge: View {
    let outcome: SessionOutcome

    var body: some View {
        let (text, color): (String, Color) = switch outcome {
        case .running: ("running", .blue)
        case .completed: ("done", .green)
        case .endedEarly: ("early", .orange)
        case .abandoned: ("abandoned", .red)
        }
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
