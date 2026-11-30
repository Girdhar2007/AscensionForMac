import AscensionCore
import SwiftUI

/// One row of 15- or 30-minute blocks: coloured by tag, shaded by focus rating,
/// with interruption ticks, note pins and hatched untracked gaps.
/// Click a block to open its session; drag across empty blocks to backfill.
struct DayTimelineView: View {
    let blocks: [TimelineBlock]
    let tags: [Tag]
    var onSelect: (TimelineBlock) -> Void
    var onCreate: (Date, Date) -> Void
    /// Draws a "now" line when the current time falls inside the range.
    var now: Date?
    @Environment(\.themeAccent) private var accent

    @State private var dragRange: ClosedRange<Int>?

    private let barHeight: CGFloat = 46

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let width = geo.size.width / CGFloat(max(1, blocks.count))
                Canvas { ctx, size in draw(ctx, size: size, cellWidth: width) }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { g in
                                let a = index(at: g.startLocation.x, width: width), b = index(at: g.location.x, width: width)
                                dragRange = min(a, b)...max(a, b)
                            }
                            .onEnded { g in
                                defer { dragRange = nil }
                                guard let range = dragRange else { return }
                                if abs(g.translation.width) < 3 {
                                    onSelect(blocks[range.lowerBound])
                                } else {
                                    onCreate(blocks[range.lowerBound].start, blocks[range.upperBound].end)
                                }
                            }
                    )
                    .accessibilityChildren {
                        HStack(spacing: 0) {
                            ForEach(blocks) { block in
                                Rectangle().accessibilityLabel(accessibilityText(block))
                            }
                        }
                    }
            }
            .frame(height: barHeight)
            hourLabels
        }
    }

    private func index(at x: CGFloat, width: CGFloat) -> Int {
        min(max(0, Int(x / max(1, width))), blocks.count - 1)
    }

    private var hourLabels: some View {
        GeometryReader { geo in
            let width = geo.size.width / CGFloat(max(1, blocks.count))
            let cal = Calendar.current
            let hourStarts = blocks.filter { cal.component(.minute, from: $0.start) == 0 }
            // Label every hour when there's room, else every 2nd or 3rd.
            let perHour = geo.size.width / CGFloat(max(1, hourStarts.count))
            let every = perHour >= 44 ? 1 : perHour >= 24 ? 2 : 3
            ForEach(hourStarts) { block in
                let hour = cal.component(.hour, from: block.start)
                if hour % every == 0 {
                    Text(block.start.formatted(.dateTime.hour()))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .position(x: CGFloat(block.id) * width + 10, y: 7)
                }
            }
        }
        .frame(height: 14)
    }

    private func draw(_ ctx: GraphicsContext, size: CGSize, cellWidth w: CGFloat) {
        let gap: CGFloat = w > 8 ? 1.5 : 0.5
        for block in blocks {
            let rect = CGRect(x: CGFloat(block.id) * w + gap / 2, y: 0, width: max(1, w - gap), height: size.height)
            let path = Path(roundedRect: rect, cornerRadius: min(3, w / 4))
            switch block.state {
            case .tracked:
                let color = tags.tag(block.tagID).map { Color(hex: $0.colorHex) } ?? .gray
                // Rated focus 1→5 shades from faint to full; unrated sits in the middle.
                let opacity = block.focus.map { 0.3 + 0.7 * ($0 - 1) / 4 } ?? 0.7
                // Partly-filled blocks are drawn proportionally from the bottom.
                let fill = min(1, (block.workSeconds + block.breakSeconds) / block.end.timeIntervalSince(block.start))
                ctx.fill(path, with: .color(.secondary.opacity(0.12)))
                var filled = rect
                filled.origin.y = rect.maxY - rect.height * max(0.25, fill)
                filled.size.height = rect.height * max(0.25, fill)
                ctx.fill(Path(roundedRect: filled, cornerRadius: min(3, w / 4)), with: .color(color.opacity(opacity)))
            case .breakOnly:
                ctx.fill(path, with: .color(.green.opacity(0.18)))
            case .untracked, .future:
                // Empty time looks the same before and after now; the now line marks the difference.
                ctx.fill(path, with: .color(.secondary.opacity(0.09)))
            }
            // Planned blocks: a dashed outline in the planned tag's colour, behind what actually happened.
            if block.isPlanned {
                let planned = tags.tag(block.plannedTagID).map { Color(hex: $0.colorHex) } ?? .secondary
                ctx.stroke(path, with: .color(planned), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            }
            // High-friction blocks get a small amber marker at the bottom.
            if block.highFriction {
                let mark = Path(CGRect(x: rect.minX, y: rect.maxY - 3, width: rect.width, height: 3))
                ctx.fill(mark, with: .color(.yellow))
            }
            // Interruption ticks at their exact time.
            for i in block.interruptions {
                let x = CGFloat(block.id) * w + w * CGFloat(i.at.timeIntervalSince(block.start) / block.end.timeIntervalSince(block.start))
                let tick = Path(CGRect(x: x - 1, y: 0, width: 2, height: 10))
                ctx.fill(tick, with: .color(i.kind == .external ? .red : .orange))
            }
            if !block.notes.isEmpty {
                let dot = Path(ellipseIn: CGRect(x: rect.midX - 2.5, y: rect.maxY - 8, width: 5, height: 5))
                ctx.fill(dot, with: .color(.primary.opacity(0.8)))
            }
        }
        // Now: a thin line with a dot on top.
        if let now, let first = blocks.first, let last = blocks.last, now > first.start, now < last.end {
            let span = last.end.timeIntervalSince(first.start)
            let x = size.width * CGFloat(now.timeIntervalSince(first.start) / span)
            ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(accent))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: 0, width: 8, height: 8)), with: .color(accent))
        }
        if let range = dragRange {
            let rect = CGRect(x: CGFloat(range.lowerBound) * w, y: 0, width: CGFloat(range.count) * w, height: size.height)
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(.accentColor), lineWidth: 2)
        }
    }

    private func accessibilityText(_ block: TimelineBlock) -> String {
        let time = Fmt.time(block.start)
        switch block.state {
        case .future: return "\(time), upcoming"
        case .untracked: return "\(time), nothing logged"
        case .breakOnly: return "\(time), break"
        case .tracked:
            var parts = ["\(time)", tags.tag(block.tagID)?.name ?? "Untagged", "\(Fmt.duration(block.workSeconds)) focused"]
            if let f = block.focus { parts.append("focus \(Int(f.rounded())) of 5") }
            if !block.interruptions.isEmpty { parts.append("\(block.interruptions.count) interruptions") }
            if block.highFriction { parts.append("high friction") }
            if block.isPlanned { parts.append("planned \(tags.tag(block.plannedTagID)?.name ?? "")") }
            return parts.joined(separator: ", ")
        }
    }
}
