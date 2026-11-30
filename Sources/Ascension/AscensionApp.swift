import AppKit
import AscensionCore
import SwiftUI

@main
struct AscensionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Ascension", id: "main") {
            MainWindow(model: model)
        }
        .defaultSize(width: 1120, height: 780)
        .defaultLaunchBehavior(.suppressed)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Start Session…") { model.showQuickStart() }
                Button("Quick Note…") { model.showNote() }
                Button("Shut Down the Day…") { model.openShutdownRitual() }
                Divider()
                Button("Export JSON…") { model.export(csv: false) }
                Button("Export Sessions CSV…") { model.export(csv: true) }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), i + 1 < CommandLine.arguments.count {
            DebugSnapshots.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--mini-timer-test"), i + 1 < CommandLine.arguments.count {
            MiniTimerTest.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--app-icon"), i + 1 < CommandLine.arguments.count {
            AppIconArt.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            exit(0)
        }
        if CommandLine.arguments.contains("--dock-test") {
            DockTest.run()
            exit(0)
        }
        if CommandLine.arguments.contains("--rounds-test") {
            RoundsTest.run()
            exit(0)
        }
        if CommandLine.arguments.contains("--ocean-bench") {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            OceanBench.run()
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--demo-db"), i + 1 < CommandLine.arguments.count {
            DebugSnapshots.writeDemoDatabase(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            exit(0)
        }
        #endif
        // Menu-bar-only unless "Show in Dock" is on.
        AppModel.shared.applyDockPolicy()
        AppModel.shared.launch()
    }

    /// Clicking the Dock icon opens the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppModel.shared.openMain() }
        return true
    }
}

struct MainWindow: View {
    @Bindable var model: AppModel
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(MainSection.allCases, selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) { s in
                Label(s.rawValue, systemImage: s.icon).tag(s)
            }
            .scrollContentBackground(model.settings.oceanTheme ? .hidden : .automatic)
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            switch model.section {
            case .today: TodayView(model: model)
            case .plan: PlanView(model: model)
            case .journal: JournalGate(model: model)
            case .goals: GoalsView(model: model)
            case .insights: InsightsView(model: model)
            case .search: SearchView(model: model)
            case .tags: TagsView(model: model)
            case .settings: SettingsView(model: model)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.updateSettings { $0.theme = $0.oceanTheme ? "system" : "ocean" }
                } label: {
                    Image(systemName: model.settings.oceanTheme ? "water.waves" : "circle.lefthalf.filled")
                }
                .help(model.settings.oceanTheme ? "Switch to the normal theme" : "Switch to the ocean theme")
            }
        }
        .oceanThemed(model.settings)
        .environment(\.oceanSurfaces, model.settings.oceanTheme)
        // Give the content the room in a narrow window; the toolbar button still shows the sidebar.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width < 720, columns != .detailOnly { columns = .detailOnly }
            else if width > 900, columns == .detailOnly { columns = .all }
        }
    }
}
