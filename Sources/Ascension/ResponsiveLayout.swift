import SwiftUI

/// The width a screen's content is laid out at (the window's, or the minimum when the window is narrower).
private struct ContentWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1200
}

extension EnvironmentValues {
    var contentWidth: CGFloat {
        get { self[ContentWidthKey.self] }
        set { self[ContentWidthKey.self] = newValue }
    }
}

/// Fits a screen to the window. Content takes the full window width down to `minWidth`;
/// below that it keeps `minWidth` and a horizontal scroll bar appears.
/// `vertical: false` is for screens that scroll vertically on their own (forms, lists, split views).
struct ResponsiveScroll<Content: View>: View {
    var minWidth: CGFloat = 520
    var vertical = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, minWidth)
            ScrollView(vertical ? [.horizontal, .vertical] : .horizontal) {
                content()
                    .environment(\.contentWidth, width)
                    .frame(width: width, alignment: .topLeading)
                    .frame(height: vertical ? nil : geo.size.height, alignment: .top)
            }
            .scrollIndicators(.visible, axes: geo.size.width < minWidth ? .horizontal : [])
            // Short pages start at the top instead of floating in the middle.
            .defaultScrollAnchor(.topLeading, for: .alignment)
        }
    }
}

/// Side by side when there's room, stacked when there isn't.
struct AdaptiveStack<Content: View>: View {
    var threshold: CGFloat
    var spacing: CGFloat = 20
    @ViewBuilder var content: () -> Content
    @Environment(\.contentWidth) private var width

    var body: some View {
        let layout = width >= threshold
            ? AnyLayout(HStackLayout(alignment: .top, spacing: spacing))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
        layout(content)
    }
}

extension View {
    /// A width cap that only applies while the view sits beside something (see `AdaptiveStack`).
    func maxWidth(_ cap: CGFloat, whenWiderThan threshold: CGFloat) -> some View {
        modifier(SideBySideCap(cap: cap, threshold: threshold))
    }
}

private struct SideBySideCap: ViewModifier {
    let cap: CGFloat
    let threshold: CGFloat
    @Environment(\.contentWidth) private var width

    func body(content: Content) -> some View {
        content.frame(maxWidth: width >= threshold ? cap : .infinity, alignment: .topLeading)
    }
}

/// A segmented picker that turns into a pop-up menu when its labels don't fit.
struct FittingSegmentedPicker<Value: Hashable, Label: View>: View {
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> Label

    var body: some View {
        ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented).fixedSize()
            picker.pickerStyle(.menu).fixedSize()
        }
    }

    private var picker: some View {
        Picker("", selection: $selection) {
            ForEach(options, id: \.self) { label($0).tag($0) }
        }
        .labelsHidden()
    }
}
