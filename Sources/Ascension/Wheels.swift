import SwiftUI

/// A scroll wheel over any list of values: scroll or drag, click a row, or use the arrow keys.
/// The selected row sits in the middle on a highlight band.
struct ValueWheel<Value: Hashable, Label: View>: View {
    let values: [Value]
    @Binding var selection: Value
    var visibleRows = 3
    var accessibilityName = "Value"
    /// Row height; the selected value's font scales with it.
    var rowHeight: CGFloat = 24
    @ViewBuilder var label: (Value) -> Label

    @State private var position: Value?
    @FocusState private var focused: Bool
    @Environment(\.themeAccent) private var accent

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(values, id: \.self) { v in
                    label(v)
                        .font(v == selection
                              ? .system(size: rowHeight * 0.8, weight: .semibold, design: .rounded)
                              : .system(size: rowHeight * 0.5, design: .rounded))
                        .foregroundStyle(v == selection ? .primary : .secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: rowHeight)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.snappy) { position = v } }
                        .id(v)
                }
            }
            .scrollTargetLayout()
        }
        // Margins so the first and last values can reach the middle.
        .contentMargins(.vertical, rowHeight * CGFloat(visibleRows / 2), for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $position, anchor: .center)
        .frame(height: rowHeight * CGFloat(visibleRows))
        .background {
            RoundedRectangle(cornerRadius: rowHeight / 4).fill(accent.opacity(0.2)).frame(height: rowHeight)
        }
        .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.upArrow) { step(-1) }
        .onKeyPress(.downArrow) { step(1) }
        .onAppear { position = selection }
        .onChange(of: selection) { _, v in if position != v { position = v } }
        .onChange(of: position) { _, p in if let p, p != selection { selection = p } }
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityAdjustableAction { direction in _ = step(direction == .increment ? 1 : -1) }
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        guard let i = values.firstIndex(of: selection) else { return .ignored }
        let j = min(values.count - 1, max(0, i + delta))
        withAnimation(.snappy) { position = values[j] }
        return .handled
    }
}
