import SwiftUI

public enum InsightsWidgetSize: Sendable { case small, medium, large }

/// The deep-ocean widget: today's focus, the week, tags, goals and one insight.
public struct InsightsWidgetView: View {
    let snapshot: InsightsSnapshot
    let size: InsightsWidgetSize
    /// False when the app hasn't written anything yet (or the widget can't read it).
    let hasData: Bool

    public init(snapshot: InsightsSnapshot, size: InsightsWidgetSize, hasData: Bool = true) {
        self.snapshot = snapshot; self.size = size; self.hasData = hasData
    }

    public var body: some View {
        Group {
            if !hasData {
                VStack(spacing: 6) {
                    Image(systemName: "mountain.2.fill").font(.title2).foregroundStyle(Ocean.cyan)
                    Text("Open Ascension").font(.headline)
                    Text("to fill this in").font(.caption).foregroundStyle(Ocean.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch size {
                case .small: small
                case .medium: medium
                case .large: large
                }
            }
        }
        .foregroundStyle(.white)
    }

    // MARK: Sizes

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            todayTotal(size: 32)
            if let live = snapshot.live { LiveLine(live: live) } else { delta }
            Spacer(minLength: 4)
            WeekBars(days: snapshot.week, labels: false).frame(height: 30)
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                header
                todayTotal(size: 32)
                delta
                Spacer(minLength: 2)
                if let live = snapshot.live { LiveLine(live: live) } else { statLine }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                WeekBars(days: snapshot.week, labels: true).frame(height: 62)
                Spacer(minLength: 0)
                if let insight = snapshot.insight { InsightLine(text: insight) } else { tagStrip }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    header
                    todayTotal(size: 38)
                }
                Spacer()
                delta
            }
            if let live = snapshot.live { LiveLine(live: live) }
            HStack(spacing: 0) {
                Stat(value: "\(snapshot.blocks)", label: "blocks")
                Stat(value: "\(snapshot.deepBlocks)", label: "deep")
                Stat(value: snapshot.focusQuality.map { String(format: "%.1f", $0) } ?? "–", label: "focus")
                Stat(value: "\(snapshot.interruptions)", label: "interrupts")
            }
            WeekBars(days: snapshot.week, labels: true).frame(height: 70)
            if !snapshot.tags.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(snapshot.tags.prefix(3).enumerated()), id: \.offset) { _, t in TagBar(slice: t, total: tagMax) }
                }
            }
            if !snapshot.goals.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(snapshot.goals.prefix(2).enumerated()), id: \.offset) { _, g in GoalBar(goal: g) }
                }
            }
            Spacer(minLength: 0)
            if let insight = snapshot.insight { InsightLine(text: insight) }
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 4) {
            Text("TODAY").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Ocean.cyan)
            Spacer(minLength: 4)
            if snapshot.streak > 1 {
                Image(systemName: "flame.fill").font(.caption2).foregroundStyle(.orange)
                Text("\(snapshot.streak)").font(.caption2.weight(.semibold)).monospacedDigit()
            }
        }
    }

    private func todayTotal(size: CGFloat) -> some View {
        Text(Ocean.duration(snapshot.todaySeconds))
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .minimumScaleFactor(0.6)
            .lineLimit(1)
    }

    /// "▲ 37m vs avg", or nothing without a week of history.
    @ViewBuilder private var delta: some View {
        if snapshot.averageSeconds > 0 {
            let d = snapshot.todaySeconds - snapshot.averageSeconds
            HStack(spacing: 3) {
                Image(systemName: d >= 0 ? "arrow.up" : "arrow.down").font(.caption2.weight(.bold))
                Text("\(Ocean.duration(abs(d))) vs avg").font(.caption)
            }
            .foregroundStyle(d >= 0 ? Ocean.mint : Ocean.dim)
        }
    }

    private var statLine: some View {
        Text("\(snapshot.blocks) blocks · \(snapshot.deepBlocks) deep")
            .font(.caption).foregroundStyle(Ocean.dim)
    }

    private var tagMax: Double { snapshot.tags.map(\.seconds).max() ?? 1 }

    @ViewBuilder private var tagStrip: some View {
        if !snapshot.tags.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(snapshot.tags.prefix(2).enumerated()), id: \.offset) { _, t in TagBar(slice: t, total: tagMax) }
            }
        }
    }
}

// MARK: - Parts

private struct LiveLine: View {
    let live: InsightsSnapshot.Live

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(live.isBreak ? Ocean.mint : Color(widgetHex: live.colorHex)).frame(width: 7, height: 7)
            Text(live.isBreak ? "Break" : live.label).font(.caption.weight(.medium)).lineLimit(1)
            Spacer(minLength: 2)
            Group {
                if let text = live.frozenText {
                    Text(text)
                } else if let end = live.endsAt, end > Date() {
                    Text(timerInterval: Date()...end, countsDown: true)
                } else if let from = live.countsUpFrom {
                    Text(from, style: .timer)
                }
            }
            .font(.caption.weight(.semibold)).monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 60, alignment: .trailing)
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(.white.opacity(0.1), in: Capsule())
    }
}

private struct WeekBars: View {
    let days: [InsightsSnapshot.Day]
    let labels: Bool

    var body: some View {
        let top = max(3600, days.map(\.seconds).max() ?? 0)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                VStack(spacing: 3) {
                    GeometryReader { geo in
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(d.isToday ? Ocean.cyan : .white.opacity(0.3))
                                .frame(height: max(3, geo.size.height * d.seconds / top))
                        }
                    }
                    if labels {
                        Text(d.label).font(.system(size: 9, weight: d.isToday ? .bold : .regular))
                            .foregroundStyle(d.isToday ? Ocean.cyan : Ocean.dim)
                    }
                }
            }
        }
    }
}

private struct TagBar: View {
    let slice: InsightsSnapshot.Slice
    let total: Double

    var body: some View {
        HStack(spacing: 6) {
            Text(slice.name).font(.caption).lineLimit(1).frame(width: 96, alignment: .leading)
            GeometryReader { geo in
                Capsule().fill(Color(widgetHex: slice.colorHex))
                    .frame(width: max(4, geo.size.width * slice.seconds / max(1, total)))
                    .frame(maxHeight: .infinity)
            }
            .frame(height: 6)
            Text(Ocean.duration(slice.seconds)).font(.caption2).foregroundStyle(Ocean.dim).monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
    }
}

private struct GoalBar: View {
    let goal: InsightsSnapshot.GoalLine

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(goal.title).font(.caption).lineLimit(1)
                Spacer(minLength: 4)
                Text(goal.detail).font(.caption2).foregroundStyle(Ocean.dim).monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(goal.onPace ? Ocean.mint : .orange)
                        .frame(width: max(4, geo.size.width * min(1, goal.fraction)))
                }
            }
            .frame(height: 5)
        }
    }
}

private struct Stat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(Ocean.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InsightLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "sparkles").font(.caption2).foregroundStyle(Ocean.cyan)
            Text(text).font(.caption).lineLimit(2).foregroundStyle(.white.opacity(0.85))
        }
    }
}

// MARK: - Style

/// The deep-ocean background, also used by the widget's container.
public struct OceanWidgetBackground: View {
    public init() {}
    public var body: some View {
        LinearGradient(colors: [Color(widgetHex: "#0B1E36"), Color(widgetHex: "#132C63")], startPoint: .top, endPoint: .bottom)
    }
}

enum Ocean {
    static let cyan = Color(widgetHex: "#00F2FE")
    static let mint = Color(widgetHex: "#A7F3D0")
    static let dim = Color.white.opacity(0.6)

    /// "2h 42m", "45m".
    static func duration(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}

extension Color {
    init(widgetHex hex: String) {
        let v = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x999999
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
