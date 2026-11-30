import AppKit
import AscensionCore
import SwiftUI

/// A Spotlight-style panel: takes keyboard input without activating the app,
/// so the app you're working in stays frontmost.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { close() }
}

final class PanelController {
    private var panel: FloatingPanel?
    /// Read when a panel opens, for the theme.
    var theme: () -> AppSettings = { AppSettings() }

    var isShowing: Bool { panel?.isVisible == true }

    func show<Content: View>(_ content: Content) {
        close()
        let settings = theme()
        let host = NSHostingController(rootView: content.padding(18).frame(width: 440).oceanThemed(settings, density: .compact))
        host.sizingOptions = [.preferredContentSize]
        let panel = FloatingPanel(contentViewController: host)
        if settings.oceanTheme { panel.appearance = NSAppearance(named: .darkAqua) }
        panel.styleMask = [.nonactivatingPanel, .titled, .fullSizeContentView, .closable]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.layoutIfNeeded()
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - frame.height * 0.18))
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    func close() {
        panel?.close()
        panel = nil
    }
}
