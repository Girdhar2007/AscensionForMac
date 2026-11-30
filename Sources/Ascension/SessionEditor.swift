import AscensionCore
import SwiftUI

/// Edit or backfill a block: tag, intention, times on wheels, outcome and a quick reflection.
struct SessionEditor: View {
    let model: AppModel
    @State var session: Session
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date()
    @State private var end = Date()
    @State private var times: [Date] = []
    @State private var confirmDelete = false
    @State private var showDetails = false

    private var isRunning: Bool { session.outcome == .running }

    var body: some View {
        let length = end.timeIntervalSince(start)
        VStack(alignment: .leading, spacing: 14) {
            TagBar(model: model, selection: Binding(get: { session.allTagIDs }, set: { ids in
                session.primaryTagID = ids.first
                session.secondaryTagIDs = Array(ids.dropFirst())
            }))
            TextField("Intention", text: $session.intention).textFieldStyle(.roundedBorder)

            HStack(alignment: .center, spacing: 16) {
                timeColumn("Start", $start)
                VStack(spacing: 2) {
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(length > 0 ? Fmt.duration(length) : "–")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(length > 0 ? Color.primary : Color.red)
                }
                .frame(maxWidth: .infinity)
                timeColumn("End", $end)
            }
            .disabled(isRunning)
            .opacity(isRunning ? 0.5 : 1)

            if !isRunning {
                Picker("", selection: $session.outcome) {
                    Text("Done").tag(SessionOutcome.completed)
                    Text("Ended early").tag(SessionOutcome.endedEarly)
                    Text("Abandoned").tag(SessionOutcome.abandoned)
                }
                .pickerStyle(.segmented).labelsHidden()
                if session.outcome != .completed {
                    TextField("Why?", text: Binding(get: { session.outcomeReason ?? "" },
                                                    set: { session.outcomeReason = $0.nilIfBlank }))
                        .textFieldStyle(.roundedBorder)
                }
            }

            RatingPicker(title: "Focus", value: $session.focus)
            RatingPicker(title: "Energy", value: $session.energy)
            if !session.intention.isEmpty {
                Picker("", selection: $session.intentionDone) {
                    Text("Intention done").tag(Optional(true))
                    Text("Not yet").tag(Optional(false))
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            TextField("Note", text: Binding(get: { session.reflection ?? "" }, set: { session.reflection = $0.nilIfBlank }),
                      axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)

            if !isNew {
                DisclosureGroup("Details", isExpanded: $showDetails) { details }
            }

            HStack {
                if !isNew && !isRunning {
                    if confirmDelete {
                        Text("Delete?").foregroundStyle(.secondary)
                        Button("Delete", role: .destructive) {
                            try? model.store.deleteSession(session.id)
                            dismiss()
                        }
                        Button("Keep") { confirmDelete = false }
                    } else {
                        Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                            .help("Delete")
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isRunning && end <= start)
            }
        }
        .padding(20)
        .frame(width: 460)
        .oceanThemed(model.settings, density: .compact)
        .onAppear {
            start = session.start
            end = session.end ?? Date()
            times = Self.timeSteps(around: session.start, keeping: [start, end], clock: model.clock)
        }
    }

    private func timeColumn(_ title: String, _ value: Binding<Date>) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ValueWheel(values: times, selection: value, visibleRows: 5, accessibilityName: "\(title) time") { d in
                Text(Fmt.time(d))
            }
            .frame(width: 120)
        }
    }

    /// Every 5 minutes across the block's day (day start to day start), plus the block's own exact times.
    static func timeSteps(around date: Date, keeping exact: [Date], clock: DayClock) -> [Date] {
        let day = clock.interval(forDay: clock.dayDate(for: date))
        var steps = stride(from: day.start.timeIntervalSince1970, to: day.end.timeIntervalSince1970, by: 300)
            .map { Date(timeIntervalSince1970: $0) }
        steps.append(contentsOf: exact.filter { day.contains($0) })
        return Array(Set(steps)).sorted()
    }

    @ViewBuilder
    private var details: some View {
        let segments = model.store.segments(session: session.id)
        let interruptions = model.store.interruptions(session: session.id)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(segments) { seg in
                HStack {
                    Text(label(seg.kind))
                    Spacer()
                    Text("\(Fmt.time(seg.start))–\(seg.end.map(Fmt.time) ?? "now")").monospacedDigit()
                    Text(Fmt.duration(seg.duration(now: Date()))).monospacedDigit().frame(width: 60, alignment: .trailing)
                }
                .foregroundStyle(seg.kind.isWork ? .primary : .secondary)
            }
            ForEach(interruptions) { i in
                Text("\(Fmt.time(i.at)) · \(i.kind == .external ? "external" : "self")" + (i.reason.map { " · \($0)" } ?? ""))
                    .foregroundStyle(.secondary)
            }
            PuritySection(model: model, session: session)
        }
        .font(.callout)
        .padding(.top, 6)
    }

    private func label(_ kind: SegmentKind) -> String {
        switch kind {
        case .work: "Work"
        case .overtime: "Overtime"
        case .breakTime: "Break"
        case .pause: "Pause"
        case .idle: "Away"
        }
    }

    private func save() {
        do {
            if isNew {
                var s = try model.store.addManualBlock(tagID: session.primaryTagID, start: start, end: end,
                                                       intention: session.intention)
                s.secondaryTagIDs = session.secondaryTagIDs
                s.focus = session.focus
                s.energy = session.energy
                s.intentionDone = session.intentionDone
                s.reflection = session.reflection
                try model.store.save(s)
            } else {
                try model.store.save(session)
                if !isRunning, start != session.start || end != session.end {
                    try model.store.retime(session.id, start: start, end: end)
                }
                model.engine.refresh()
            }
            dismiss()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

/// A-14: share of the session spent in apps and sites marked on-task for its tag.
private struct PuritySection: View {
    let model: AppModel
    let session: Session

    var body: some View {
        let _ = model.store.revision
        let report = model.store.purity(session: session)
        if report.sampledSeconds > 0 {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("On task", value: report.purity.map { Fmt.percent($0) } ?? "–").padding(.top, 6)
                ForEach(report.targets.prefix(8), id: \.target) { t in
                    HStack {
                        Text(t.target).lineLimit(1)
                        Spacer()
                        Text(Fmt.duration(t.seconds)).monospacedDigit().foregroundStyle(.secondary)
                        Picker("", selection: Binding(get: { t.onTask }, set: { v in
                            try? model.store.mark(pattern: t.target, tagID: session.primaryTagID, onTask: v)
                        })) {
                            Text("Unmarked").tag(Bool?.none)
                            Text("On task").tag(Optional(true))
                            Text("Off task").tag(Optional(false))
                        }
                        .labelsHidden().frame(width: 110)
                    }
                }
            }
        }
    }
}
