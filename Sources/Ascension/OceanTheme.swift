import AppKit
import AscensionCore
import SwiftUI

/// The deep ocean palette.
enum Ocean {
    static let abyss = Color(hex: "#0B1E36")
    static let trench = Color(hex: "#050E1C")
    static let deep = Color(hex: "#1E3A8A")
    static let glow = Color(hex: "#00F2FE")
    static let mint = Color(hex: "#A7F3D0")
    static let foam = Color(hex: "#D1FAE5")
}

extension AppSettings {
    var oceanTheme: Bool { theme == "ocean" }
}

private struct ThemeAccentKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    /// The accent for charts and highlights: glow cyan under the ocean theme, else the system accent.
    var themeAccent: Color {
        get { self[ThemeAccentKey.self] }
        set { self[ThemeAccentKey.self] = newValue }
    }
}

extension View {
    /// Applies the deep ocean look (dark, cyan accent, animated sea behind) when it's switched on.
    func oceanThemed(_ settings: AppSettings, density: OceanBackground.Density = .full) -> some View {
        modifier(OceanThemeModifier(enabled: settings.oceanTheme, animated: settings.animateBackground, density: density))
    }
}

private struct OceanThemeModifier: ViewModifier {
    let enabled: Bool
    let animated: Bool
    let density: OceanBackground.Density

    func body(content: Content) -> some View {
        if enabled {
            content
                .groupBoxStyle(OceanGroupBoxStyle())
                .tint(Ocean.glow)
                .environment(\.themeAccent, Ocean.glow)
                .environment(\.oceanSurfaces, true)
                .preferredColorScheme(.dark)
                .environment(\.colorScheme, .dark)
                .background { OceanBackground(density: density, animated: animated).ignoresSafeArea() }
        } else {
            content
        }
    }
}

/// An animated deep-sea scene, drawn in code: gradient water, light rays from the surface,
/// kelp, rising bubbles and glowing fish. Freezes when animation is off or Reduce Motion is on.
struct OceanBackground: View {
    enum Density { case full, compact }

    var density: Density = .full
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Full frame rate while you're using the window; a slow drift while it sits behind other apps.
    @Environment(\.controlActiveState) private var activeState
    /// Only animate while the window is actually on screen (closed menu bar panels stay alive in memory).
    @State private var onScreen = false

    var body: some View {
        let moving = animated && !reduceMotion
        // The small menu bar and panel scenes don't need full frame rate.
        let fps: Double = activeState == .inactive ? 8 : density == .compact ? 15 : 24
        TimelineView(.animation(minimumInterval: 1.0 / fps, paused: !moving || !onScreen)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                OceanScene.draw(in: &ctx, size: size, time: moving ? t : 0, density: density)
            }
        }
        .background(WindowVisibility(isVisible: $onScreen))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Reports whether the hosting window is visible and not fully covered.
private struct WindowVisibility: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> VisibilityView {
        let v = VisibilityView()
        v.onChange = { visible in if isVisible != visible { isVisible = visible } }
        return v
    }

    func updateNSView(_ nsView: VisibilityView, context: Context) {
        nsView.onChange = { visible in if isVisible != visible { isVisible = visible } }
    }

    final class VisibilityView: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { report(); return }
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                                              NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification]
            for name in names {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
            report()
        }

        private func report() {
            guard let window else { onChange(false); return }
            onChange(window.isVisible && window.occlusionState.contains(.visible) && !window.isMiniaturized)
        }

        isolated deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}

/// Pure drawing code, deterministic from time and size.
enum OceanScene {
    struct Fish {
        var depth: Double      // 0 = far, 1 = near
        var y: Double          // 0…1 of the height
        var speed: Double      // points per second
        var phase: Double
        var leftward: Bool
        var hue: Double        // 0 = glow cyan, 1 = mint
    }

    /// The same fish every launch.
    static let fish: [Fish] = {
        var rng = Wave(seed: 11)
        return (0..<9).map { _ in
            let depth = rng.next()
            return Fish(depth: depth, y: 0.18 + rng.next() * 0.7, speed: 10 + depth * 26, phase: rng.next() * 1000,
                        leftward: rng.next() < 0.5, hue: rng.next())
        }
    }()

    static let bubbles: [(x: Double, size: Double, speed: Double, phase: Double)] = {
        var rng = Wave(seed: 23)
        return (0..<34).map { _ in (rng.next(), 1.5 + rng.next() * 4, 12 + rng.next() * 26, rng.next() * 1000) }
    }()

    static func draw(in ctx: inout GraphicsContext, size: CGSize, time t: Double, density: OceanBackground.Density) {
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        let rect = CGRect(origin: .zero, size: size)

        // Water: lighter near the surface, near-black in the trench.
        ctx.fill(Path(rect), with: .linearGradient(
            Gradient(stops: [
                .init(color: Ocean.deep.opacity(0.95), location: 0),
                .init(color: Ocean.abyss, location: 0.45),
                .init(color: Ocean.trench, location: 1),
            ]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))

        // A soft glow pool near the top.
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.15, y: -h * 0.35, width: w * 0.9, height: h * 0.7)),
                 with: .radialGradient(Gradient(colors: [Ocean.glow.opacity(0.10), .clear]),
                                       center: CGPoint(x: w * 0.6, y: 0), startRadius: 0, endRadius: max(w, h) * 0.55))

        // Light rays from the surface, slowly swaying.
        var rays = ctx
        rays.blendMode = .plusLighter
        for i in 0..<5 {
            let base = w * (0.12 + Double(i) * 0.2) + sin(t * 0.12 + Double(i) * 1.7) * w * 0.04
            let spread = w * (0.05 + 0.03 * sin(t * 0.2 + Double(i)))
            let lean = w * 0.18
            var p = Path()
            p.move(to: CGPoint(x: base - spread * 0.3, y: 0))
            p.addLine(to: CGPoint(x: base + spread * 0.3, y: 0))
            p.addLine(to: CGPoint(x: base + lean + spread, y: h * 0.85))
            p.addLine(to: CGPoint(x: base + lean - spread, y: h * 0.85))
            p.closeSubpath()
            let alpha = 0.035 + 0.025 * sin(t * 0.3 + Double(i) * 2.1)
            rays.fill(p, with: .linearGradient(Gradient(colors: [Ocean.foam.opacity(alpha), .clear]),
                                               startPoint: CGPoint(x: base, y: 0), endPoint: CGPoint(x: base + lean, y: h * 0.85)))
        }

        // Far fish, blurred by distance.
        let fishCount = density == .full ? fish.count : 4
        // Far fish: small and faint (no blur filter, which is costly every frame).
        for f in fish.prefix(fishCount) where f.depth < 0.45 { drawFish(f, in: &ctx, size: size, time: t, opacity: 0.12 + f.depth * 0.2) }

        // Kelp along the floor.
        if density == .full {
            for i in 0..<7 {
                let x = w * (0.04 + Double(i) * 0.15) + sin(Double(i) * 3.3) * 20
                let height = h * (0.12 + 0.1 * (0.5 + 0.5 * sin(Double(i) * 2.2)))
                var p = Path()
                p.move(to: CGPoint(x: x, y: h))
                let segments = 6
                for s in 1...segments {
                    let k = Double(s) / Double(segments)
                    let sway = sin(t * 0.6 + Double(i) + k * 2.5) * 10 * k
                    p.addLine(to: CGPoint(x: x + sway, y: h - height * k))
                }
                ctx.stroke(p, with: .color(Ocean.mint.opacity(0.10)), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
        }

        // Now and then a shark cruises through, behind the nearer fish.
        drawShark(in: &ctx, size: size, time: t, density: density)

        // A small school drifting together.
        let schoolX = (t * 18).truncatingRemainder(dividingBy: w + 260) - 130
        let schoolY = h * 0.42 + sin(t * 0.25) * h * 0.06
        let schoolSize = density == .full ? 9 : 5
        for k in 0..<schoolSize {
            let kd = Double(k)
            let column = Double(k % 3), row = Double(k / 3)
            let dx: Double = column * 16 + sin(kd * 7.1) * 6
            let dy: Double = row * 11 + cos(kd * 3.3) * 4
            let bob: Double = sin(t * 2 + kd) * 2
            let tiny = Fish(depth: 0.35, y: 0, speed: 0, phase: kd * 13, leftward: false, hue: 0.2)
            drawFishBody(tiny, at: CGPoint(x: schoolX + dx, y: schoolY + dy + bob), length: 11, time: t, in: &ctx, opacity: 0.35)
        }

        // Bubbles rising and wobbling.
        let bubbleCount = density == .full ? bubbles.count : 14
        for b in bubbles.prefix(bubbleCount) {
            let travel: Double = h + 40
            let risen: Double = (t * b.speed + b.phase).truncatingRemainder(dividingBy: travel)
            let y: Double = h + 20 - risen
            let x: Double = b.x * w + sin(t * 0.9 + b.phase) * 6
            let r = b.size
            let circle = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            ctx.stroke(circle, with: .color(Ocean.foam.opacity(0.22)), lineWidth: 0.8)
            ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.4, y: y - r * 0.55, width: r * 0.5, height: r * 0.4)),
                     with: .color(Ocean.foam.opacity(0.25)))
        }

        // Near fish with a soft glow.
        // Near fish with a soft halo (a radial gradient: much cheaper than blurring a layer).
        for f in fish.prefix(fishCount) where f.depth >= 0.45 {
            let p = fishPosition(f, size: size, time: t)
            let r = (18 + f.depth * 46) * 0.9
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r * 0.6, width: r * 2, height: r * 1.2)),
                     with: .radialGradient(Gradient(colors: [Ocean.glow.opacity(0.10), .clear]), center: p,
                                           startRadius: 0, endRadius: r))
        }
        for f in fish.prefix(fishCount) where f.depth >= 0.45 { drawFish(f, in: &ctx, size: size, time: t) }

        // Vignette, so content stays readable over the scene.
        ctx.fill(Path(rect), with: .radialGradient(Gradient(colors: [.clear, Ocean.trench.opacity(0.55)]),
                                                   center: CGPoint(x: w / 2, y: h / 2), startRadius: min(w, h) * 0.3,
                                                   endRadius: max(w, h) * 0.8))
    }

    static func fishPosition(_ f: Fish, size: CGSize, time t: Double) -> CGPoint {
        let length = 18 + f.depth * 46
        let span = size.width + length * 4
        var x = (t * f.speed + f.phase).truncatingRemainder(dividingBy: span) - length * 2
        if f.leftward { x = size.width - x }
        return CGPoint(x: x, y: f.y * size.height + sin(t * 0.5 + f.phase) * 14)
    }

    static func drawFish(_ f: Fish, in ctx: inout GraphicsContext, size: CGSize, time t: Double, opacity: Double? = nil) {
        drawFishBody(f, at: fishPosition(f, size: size, time: t), length: 18 + f.depth * 46, time: t, in: &ctx,
                     opacity: opacity ?? (0.16 + f.depth * 0.3))
    }

    /// A stylised fish: a teardrop body, a wagging forked tail, a fin and an eye.
    static func drawFishBody(_ f: Fish, at c: CGPoint, length L: Double, time t: Double,
                             in ctx: inout GraphicsContext, opacity: Double) {
        var g = ctx
        g.translateBy(x: c.x, y: c.y)
        if f.leftward { g.scaleBy(x: -1, y: 1) }
        let wag = sin(t * (5 + f.depth * 3) + f.phase) * L * 0.12
        let hh = L * 0.28

        var body = Path()
        body.move(to: CGPoint(x: L * 0.5, y: 0))
        body.addQuadCurve(to: CGPoint(x: -L * 0.3, y: wag * 0.3), control: CGPoint(x: L * 0.1, y: -hh * 1.4))
        body.addQuadCurve(to: CGPoint(x: L * 0.5, y: 0), control: CGPoint(x: L * 0.1, y: hh * 1.4))

        var tail = Path()
        tail.move(to: CGPoint(x: -L * 0.25, y: wag * 0.3))
        tail.addLine(to: CGPoint(x: -L * 0.55, y: -hh * 0.9 + wag))
        tail.addQuadCurve(to: CGPoint(x: -L * 0.55, y: hh * 0.9 + wag), control: CGPoint(x: -L * 0.42, y: wag))
        tail.closeSubpath()

        var fin = Path()
        fin.move(to: CGPoint(x: L * 0.12, y: -hh * 0.75))
        fin.addLine(to: CGPoint(x: -L * 0.05, y: -hh * 1.25))
        fin.addLine(to: CGPoint(x: -L * 0.02, y: -hh * 0.65))
        fin.closeSubpath()

        let front = f.hue < 0.5 ? Ocean.glow : Ocean.mint
        let back = f.hue < 0.5 ? Ocean.mint : Ocean.glow
        let shading = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [front.opacity(opacity), back.opacity(opacity * 0.6)]),
            startPoint: CGPoint(x: L * 0.5, y: 0), endPoint: CGPoint(x: -L * 0.55, y: 0))
        g.fill(tail, with: shading)
        g.fill(fin, with: shading)
        g.fill(body, with: shading)
        g.fill(Path(ellipseIn: CGRect(x: L * 0.28, y: -hh * 0.35, width: L * 0.07, height: L * 0.07)),
               with: .color(Ocean.trench.opacity(min(1, opacity * 1.6))))
    }

    /// A slow pass every so often, alternating direction, at a different depth each time.
    static func drawShark(in ctx: inout GraphicsContext, size: CGSize, time t: Double, density: OceanBackground.Density) {
        let w = size.width, h = size.height
        let L = density == .full ? min(max(w * 0.3, 160), 300) : min(max(w * 0.42, 110), 150)
        let speed = max(38, w * 0.045)
        let passDuration = (w + 2 * L) / speed
        let period = passDuration + (density == .full ? 14 : 22)
        let pass = (t / period).rounded(.down)
        let into = t - pass * period
        guard into < passDuration else { return }
        let leftward = Int(pass) % 2 == 1
        var x = into * speed - L
        if leftward { x = w - x }
        let y = h * (0.5 + 0.14 * sin(pass * 1.7)) + sin(t * 0.35) * h * 0.03
        drawSharkBody(at: CGPoint(x: x, y: y), length: L, time: t, leftward: leftward, in: &ctx)
    }

    /// A stylised shark: torpedo body, tall dorsal fin, pectoral fin, gill slits and a crescent tail.
    static func drawSharkBody(at c: CGPoint, length L: Double, time t: Double, leftward: Bool,
                              in ctx: inout GraphicsContext) {
        var g = ctx
        g.translateBy(x: c.x, y: c.y)
        if leftward { g.scaleBy(x: -1, y: 1) }
        let wag = sin(t * 1.6) * L * 0.05

        var body = Path()
        body.move(to: CGPoint(x: L * 0.5, y: L * 0.01))
        body.addCurve(to: CGPoint(x: -L * 0.36, y: -L * 0.02),
                      control1: CGPoint(x: L * 0.36, y: -L * 0.13), control2: CGPoint(x: 0, y: -L * 0.13))
        body.addLine(to: CGPoint(x: -L * 0.45, y: wag * 0.35))
        body.addLine(to: CGPoint(x: -L * 0.36, y: L * 0.035))
        body.addCurve(to: CGPoint(x: L * 0.5, y: L * 0.01),
                      control1: CGPoint(x: 0, y: L * 0.12), control2: CGPoint(x: L * 0.36, y: L * 0.1))
        body.closeSubpath()

        var dorsal = Path()
        dorsal.move(to: CGPoint(x: L * 0.1, y: -L * 0.11))
        dorsal.addQuadCurve(to: CGPoint(x: -L * 0.05, y: -L * 0.29), control: CGPoint(x: L * 0.02, y: -L * 0.2))
        dorsal.addQuadCurve(to: CGPoint(x: -L * 0.09, y: -L * 0.105), control: CGPoint(x: -L * 0.04, y: -L * 0.16))
        dorsal.closeSubpath()

        var rearDorsal = Path()
        rearDorsal.move(to: CGPoint(x: -L * 0.27, y: -L * 0.045))
        rearDorsal.addLine(to: CGPoint(x: -L * 0.33, y: -L * 0.1))
        rearDorsal.addLine(to: CGPoint(x: -L * 0.33, y: -L * 0.035))
        rearDorsal.closeSubpath()

        var pectoral = Path()
        pectoral.move(to: CGPoint(x: L * 0.16, y: L * 0.07))
        pectoral.addQuadCurve(to: CGPoint(x: -L * 0.02, y: L * 0.23), control: CGPoint(x: L * 0.1, y: L * 0.13))
        pectoral.addQuadCurve(to: CGPoint(x: L * 0.04, y: L * 0.085), control: CGPoint(x: L * 0.03, y: L * 0.13))
        pectoral.closeSubpath()

        // Crescent tail, the upper lobe longer, sweeping side to side.
        var tail = Path()
        tail.move(to: CGPoint(x: -L * 0.43, y: -L * 0.01 + wag * 0.35))
        tail.addQuadCurve(to: CGPoint(x: -L * 0.62, y: -L * 0.24 + wag), control: CGPoint(x: -L * 0.5, y: -L * 0.14 + wag))
        tail.addQuadCurve(to: CGPoint(x: -L * 0.52, y: L * 0.0 + wag * 0.7), control: CGPoint(x: -L * 0.55, y: -L * 0.08 + wag))
        tail.addQuadCurve(to: CGPoint(x: -L * 0.57, y: L * 0.14 + wag), control: CGPoint(x: -L * 0.55, y: L * 0.07 + wag))
        tail.addQuadCurve(to: CGPoint(x: -L * 0.43, y: L * 0.03 + wag * 0.35), control: CGPoint(x: -L * 0.48, y: L * 0.08 + wag * 0.5))
        tail.closeSubpath()

        let back = Color(hex: "#2B4A7A")
        let shading = GraphicsContext.Shading.linearGradient(
            Gradient(stops: [
                .init(color: back.opacity(0.85), location: 0),
                .init(color: back.opacity(0.75), location: 0.45),
                .init(color: Ocean.foam.opacity(0.4), location: 1),
            ]),
            startPoint: CGPoint(x: 0, y: -L * 0.14), endPoint: CGPoint(x: 0, y: L * 0.12))

        // A faint glow first, then the silhouette with a thin cyan rim.
        g.fill(Path(ellipseIn: CGRect(x: -L * 0.6, y: -L * 0.3, width: L * 1.2, height: L * 0.6)),
               with: .radialGradient(Gradient(colors: [Ocean.glow.opacity(0.08), .clear]), center: .zero,
                                     startRadius: 0, endRadius: L * 0.6))
        for part in [tail, dorsal, rearDorsal, pectoral, body] {
            g.fill(part, with: shading)
            g.stroke(part, with: .color(Ocean.glow.opacity(0.18)), lineWidth: 0.8)
        }
        // Gill slits and an eye.
        for i in 0..<3 {
            let gx = L * (0.27 - Double(i) * 0.03)
            var gill = Path()
            gill.move(to: CGPoint(x: gx, y: -L * 0.035))
            gill.addQuadCurve(to: CGPoint(x: gx, y: L * 0.045), control: CGPoint(x: gx - L * 0.012, y: L * 0.005))
            g.stroke(gill, with: .color(Ocean.trench.opacity(0.55)), lineWidth: 1)
        }
        g.fill(Path(ellipseIn: CGRect(x: L * 0.37, y: -L * 0.035, width: L * 0.022, height: L * 0.022)),
               with: .color(Ocean.trench.opacity(0.9)))
    }

    /// Tiny deterministic random numbers.
    struct Wave {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }
}

private struct OceanSurfacesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True under the ocean theme, so forms and lists let the sea show through.
    var oceanSurfaces: Bool {
        get { self[OceanSurfacesKey.self] }
        set { self[OceanSurfacesKey.self] = newValue }
    }
}

extension View {
    /// Hides a form's or list's own background under the ocean theme.
    func seeThrough() -> some View { modifier(SeeThrough()) }
}

private struct SeeThrough: ViewModifier {
    @Environment(\.oceanSurfaces) private var ocean
    func body(content: Content) -> some View {
        content.scrollContentBackground(ocean ? .hidden : .automatic)
    }
}

/// Darker glass panels so text stays readable over the moving sea.
struct OceanGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            configuration.label.font(.headline)
            configuration.content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ocean.abyss.opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ocean.glow.opacity(0.14), lineWidth: 1))
    }
}

extension View {
    /// A card fill: frosted grey normally, deep-water glass under the ocean theme.
    func cardBackground(_ opacity: Double, cornerRadius: CGFloat) -> some View {
        modifier(CardBackground(opacity: opacity, cornerRadius: cornerRadius))
    }
}

private struct CardBackground: ViewModifier {
    let opacity: Double
    let cornerRadius: CGFloat
    @Environment(\.oceanSurfaces) private var ocean

    func body(content: Content) -> some View {
        if ocean {
            content
                .background(Ocean.abyss.opacity(0.7), in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Ocean.glow.opacity(0.12), lineWidth: 1))
        } else {
            content.background(.quaternary.opacity(opacity), in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}
