import AscensionCore
import SwiftUI

/// Start and end wheels for the working window, in 15-minute steps across the whole day
/// (day start to day start, so past-midnight hours work), with quick presets.
struct WorkingHoursEditor: View {
    let model: AppModel

    var body: some View {
        let s = model.settings
        let lo = s.dayStartHour * 60
        let steps = Array(stride(from: lo, through: lo + 24 * 60, by: 15))
        let (start, end) = DayClock.normalisedWindow(start: s.workingWindowStartMinutes, end: s.workingWindowEndMinutes,
                                                     dayStartHour: s.dayStartHour)
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                wheel("Start", values: steps.filter { $0 < lo + 24 * 60 },
                      selection: Binding(get: { start }, set: { v in set(start: v, end: max(end, v + 60)) }))
                VStack(spacing: 2) {
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(Self.hours(end - start)).font(.headline).monospacedDigit()
                }
                .frame(minWidth: 50)
                wheel("End", values: steps.filter { $0 > lo },
                      selection: Binding(get: { end }, set: { v in set(start: min(start, v - 60), end: v) }))
            }
            HStack(spacing: 6) {
                preset("Whole day", lo, lo + 24 * 60)
                preset("9–5", 9 * 60, 17 * 60)
                preset("8am–10pm", 8 * 60, 22 * 60)
                preset("7am–midnight", 7 * 60, 24 * 60)
            }
            .controlSize(.small)
        }
    }

    private func wheel(_ title: String, values: [Int], selection: Binding<Int>) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ValueWheel(values: values, selection: selection, visibleRows: 5, accessibilityName: "\(title) time") { m in
                Text(Self.label(m))
            }
            .frame(width: 120)
        }
    }

    private func preset(_ title: String, _ s: Int, _ e: Int) -> some View {
        Button(title) { set(start: s, end: e) }
            .buttonStyle(.bordered)
    }

    private func set(start: Int, end: Int) {
        let (s, e) = DayClock.normalisedWindow(start: start, end: end, dayStartHour: model.settings.dayStartHour)
        model.updateSettings {
            $0.workingWindowStartMinutes = s
            $0.workingWindowEndMinutes = e
        }
    }

    /// "8:00 am", "1:00 am +1" for times after midnight.
    static func label(_ minutes: Int) -> String {
        var c = DateComponents()
        c.hour = (minutes / 60) % 24
        c.minute = minutes % 60
        let date = Calendar.current.date(from: c) ?? Date()
        return Fmt.time(date) + (minutes >= 24 * 60 ? " +1" : "")
    }

    /// "8:00 am – 10:00 pm"
    static func summary(_ settings: AppSettings) -> String {
        let (s, e) = DayClock.normalisedWindow(start: settings.workingWindowStartMinutes, end: settings.workingWindowEndMinutes,
                                               dayStartHour: settings.dayStartHour)
        return "\(label(s)) – \(label(e))"
    }

    static func hours(_ minutes: Int) -> String {
        minutes % 60 == 0 ? "\(minutes / 60) h" : String(format: "%.1f h", Double(minutes) / 60)
    }
}

/// A button showing the working hours that opens the editor in a popover.
struct WorkingHoursButton: View {
    let model: AppModel
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Label(WorkingHoursEditor.summary(model.settings), systemImage: "clock")
        }
        .help("Working hours")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            WorkingHoursEditor(model: model).padding(16).frame(width: 360)
        }
    }
}
