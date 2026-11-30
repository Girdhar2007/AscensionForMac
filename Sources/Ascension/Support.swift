import AppKit
import AscensionCore
import SwiftUI

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        if s.count == 3 {
            let r = Double((v >> 8) & 0xF) / 15, g = Double((v >> 4) & 0xF) / 15, b = Double(v & 0xF) / 15
            self.init(red: r, green: g, blue: b)
        } else {
            self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
        }
    }
}

extension NSColor {
    /// "#1E3A8A"
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}

enum Fmt {
    /// 24:15, or 1:02:03 past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(abs(seconds).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// 2h 15m, 45m, 0m.
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return "\(m)m"
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func percent(_ v: Double?) -> String { v.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
}

extension Array where Element == Tag {
    func tag(_ id: UUID?) -> Tag? { id.flatMap { id in first { $0.id == id } } }

    /// Depth-first order with each tag's depth, for indented pickers and lists.
    func flattened(includeArchived: Bool = false) -> [(tag: Tag, depth: Int)] {
        let visible = includeArchived ? self : filter { !$0.archived }
        let ids = Set(visible.map(\.id))
        var result: [(Tag, Int)] = []
        var seen: Set<UUID> = []
        func walk(_ tag: Tag, _ depth: Int) {
            guard seen.insert(tag.id).inserted else { return }
            result.append((tag, depth))
            for child in visible where child.parentID == tag.id { walk(child, depth + 1) }
        }
        // Roots are top-level tags, plus any whose parent is hidden.
        for root in visible where root.parentID.map({ !ids.contains($0) }) ?? true { walk(root, 0) }
        return result
    }

    /// "Study + Slythos": main tag first, then the others.
    func names(_ ids: [UUID]) -> String {
        ids.compactMap { tag($0)?.name }.joined(separator: " + ")
    }

    /// "Study › Macroeconomics"
    func path(_ id: UUID?) -> String {
        var names: [String] = []
        var current = tag(id)
        var guardCount = 0
        while let t = current, guardCount < 10 {
            names.insert(t.name, at: 0)
            current = tag(t.parentID)
            guardCount += 1
        }
        return names.joined(separator: " › ")
    }
}

struct TagLabel: View {
    let tag: Tag?
    var path: String?

    var body: some View {
        if let tag {
            Label {
                Text(path ?? tag.name)
            } icon: {
                Image(systemName: tag.icon).foregroundStyle(Color(hex: tag.colorHex))
            }
        } else {
            Label("Untagged", systemImage: "circle.dashed").foregroundStyle(.secondary)
        }
    }
}

/// Tag picker with hierarchy indentation.
struct TagPicker: View {
    let title: String
    let tags: [Tag]
    @Binding var selection: UUID?
    var noneLabel = "Untagged"

    var body: some View {
        Picker(title, selection: $selection) {
            Text(noneLabel).tag(UUID?.none)
            ForEach(tags.flattened(), id: \.tag.id) { item in
                Text(String(repeating: "    ", count: item.depth) + item.tag.name).tag(Optional(item.tag.id))
            }
        }
    }
}

/// 1–5 rating as a segmented control (selection is clearly visible; digits work in the reflection panel).
struct RatingPicker: View {
    let title: String
    @Binding var value: Int?

    var body: some View {
        HStack {
            Text(title).frame(width: 60, alignment: .leading)
            Picker(title, selection: $value) {
                ForEach(1...5, id: \.self) { n in Text("\(n)").tag(Optional(n)) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
        }
    }
}
