import AppKit
import AscensionCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    enum Tab: String, CaseIterable, Identifiable {
        case general = "General", journal = "Journal & goals", integrations = "Calendar & automations"
        case focus = "Focus tools", activity = "Activity", data = "Your data"
        var id: String { rawValue }
    }

    @State private var tab: Tab

    init(model: AppModel, tab: Tab = .general) {
        self.model = model
        _tab = State(initialValue: tab)
    }

    var body: some View {
        ResponsiveScroll(minWidth: 440, vertical: false) {
        VStack(spacing: 0) {
            FittingSegmentedPicker(selection: $tab, options: Tab.allCases) { Text($0.rawValue) }
                .frame(maxWidth: .infinity)
                .padding([.horizontal, .top], 20)
            switch tab {
            case .general: general
            case .journal: journal
            case .integrations: IntegrationsSettings(model: model)
            case .focus: FocusToolsSettings(model: model)
            case .activity: ActivitySettings(model: model)
            case .data: DataSettings(model: model)
            }
        }
        }
    }

    private var general: some View {
        let _ = model.minute // re-read launch-at-login status after toggling
        let s = model.settings
        return Form {
            Section("Appearance") {
                Toggle("Ocean theme", isOn: Binding(get: { s.oceanTheme }, set: { v in model.updateSettings { $0.theme = v ? "ocean" : "system" } }))
                Toggle("Animated sea", isOn: binding(\.animateBackground)).disabled(!s.oceanTheme)
            }
            Section("Timer") {
                ForEach(s.presets.indices, id: \.self) { i in
                    PresetRow(preset: s.presets[i]) { new in model.updateSettings { $0.presets[i] = new } } onDelete: {
                        model.updateSettings { $0.presets.remove(at: i) }
                    }
                }
                Button("Add preset") {
                    model.updateSettings { $0.presets.append(Preset(name: "Custom", mode: .custom, workMinutes: 45, shortBreakMinutes: 10)) }
                }
                stepper("Resume prompt after", \.longPauseMinutes, 1...60, unit: "min")
                stepper("Flow break = work ÷", \.flowtimeBreakDivisor, 2...10, unit: "")
                Toggle("Sound at interval end", isOn: binding(\.playSound))
            }
            Section("Idle detection") {
                Toggle("Notice when I'm away from the keyboard", isOn: binding(\.idleDetection))
                stepper("Away after", \.idleMinutes, 1...60, unit: "min without input")
                    .disabled(!s.idleDetection)
                    .opacity(s.idleDetection ? 1 : 0.5)
            }
            Section("Day and analytics") {
                stepper("Day starts at", \.dayStartHour, 0...8, unit: ":00")
                LabeledContent("Working hours") { Text(WorkingHoursEditor.summary(s)).foregroundStyle(.secondary) }
                WorkingHoursEditor(model: model).frame(maxWidth: .infinity)
                Picker("Weeks start on", selection: binding(\.weekStartsOn)) {
                    Text("Monday").tag(2)
                    Text("Sunday").tag(1)
                    Text("Saturday").tag(7)
                }
                WeekdayToggles(title: "Rest days", selection: binding(\.restDays))
                stepper("Deep block length", \.deepBlockMinutes, 15...180, step: 5, unit: "min")
                Picker("Timeline block size", selection: binding(\.blockMinutes)) {
                    Text("15 min").tag(15)
                    Text("30 min").tag(30)
                }
                stepper("Show patterns after", \.insightMinDays, 7...60, unit: "days of data")
                stepper("Flag a block after", \.frictionPauses, 1...10, unit: "pauses")
                stepper("…or more than", \.frictionSwitches, 3...60, unit: "app switches per 15 min")
            }
            Section("System") {
                Toggle("Show in Dock", isOn: binding(\.showInDock))
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
                    .disabled(!model.notifier.isAvailable)
                LabeledContent("Start or pause", value: "⌃⌥S")
                LabeledContent("Quick note", value: "⌃⌥N")
                LabeledContent("Log interruption", value: "⌃⌥I")
                if !model.notifier.isAvailable {
                    Text("Needs the bundled app.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped).seeThrough()
    }

    private var journal: some View {
        let s = model.settings
        return Form {
            Section("Rituals") {
                optionalTime("Shutdown reminder", \.shutdownReminderMinutes, default: 21 * 60)
                optionalTime("Morning intention reminder", \.morningReminderMinutes, default: 8 * 60)
                Picker("Weekly review on", selection: binding(\.weeklyReviewWeekday)) {
                    ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                }
            }
            Section("Journal") {
                Toggle("Lock the journal with Touch ID", isOn: binding(\.journalLock))
                Toggle("Share journal with exports and Claude", isOn: binding(\.shareJournal))
            }
            Section("Prompts (one per line)") {
                TextEditor(text: Binding(get: { s.journalPrompts.joined(separator: "\n") },
                                         set: { v in model.updateSettings { $0.journalPrompts = v.split(separator: "\n").map(String.init).filter { !$0.isEmpty } } }))
                    .frame(minHeight: 160)
                Button("Restore the default prompts") { model.updateSettings { $0.journalPrompts = JournalPrompts.library } }
            }
        }
        .formStyle(.grouped).seeThrough()
    }

    private func optionalTime(_ title: String, _ key: WritableKeyPath<AppSettings, Int?>, default d: Int) -> some View {
        HStack {
            Toggle(title, isOn: Binding(get: { model.settings[keyPath: key] != nil },
                                        set: { on in model.updateSettings { $0[keyPath: key] = on ? d : nil } }))
            if let m = model.settings[keyPath: key] {
                Picker("", selection: Binding(get: { m }, set: { v in model.updateSettings { $0[keyPath: key] = v } })) {
                    ForEach(Array(stride(from: 5 * 60, through: 23 * 60 + 45, by: 15)), id: \.self) { m in
                        Text(String(format: "%d:%02d", m / 60, m % 60)).tag(m)
                    }
                }
                .labelsHidden().frame(width: 100)
            }
        }
    }

    private func binding<T>(_ key: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: key] }, set: { v in model.updateSettings { $0[keyPath: key] = v } })
    }

    private func stepper(_ title: String, _ key: WritableKeyPath<AppSettings, Int>, _ range: ClosedRange<Int>,
                         step: Int = 1, unit: String) -> some View {
        Stepper(value: binding(key), in: range, step: step) {
            LabeledContent(title, value: "\(model.settings[keyPath: key])\(unit.hasPrefix(":") ? "" : " ")\(unit)")
        }
    }

}

private struct PresetRow: View {
    let preset: Preset
    var onChange: (Preset) -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            // Wraps onto a second line when the window is narrow.
            FlowLayout(spacing: 10) {
                TextField("Name", text: Binding(get: { preset.name }, set: { var p = preset; p.name = $0; onChange(p) }))
                    .labelsHidden()
                    .frame(width: 110)
                Picker("", selection: Binding(get: { preset.mode }, set: { var p = preset; p.mode = $0; onChange(p) })) {
                    Text("Countdown").tag(preset.mode == .pomodoro ? TimerMode.pomodoro : TimerMode.custom)
                    Text("Flowtime").tag(TimerMode.flowtime)
                }
                .labelsHidden().fixedSize()
                if preset.mode != .flowtime {
                    field("work", preset.workMinutes) { var p = preset; p.workMinutes = $0; onChange(p) }
                    field("break", preset.shortBreakMinutes) { var p = preset; p.shortBreakMinutes = $0; onChange(p) }
                    field("long", preset.longBreakMinutes) { var p = preset; p.longBreakMinutes = $0; onChange(p) }
                    field("every", preset.longBreakEvery) { var p = preset; p.longBreakEvery = $0; onChange(p) }
                }
            }
            Button(role: .destructive, action: onDelete) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
        }
    }

    private func field(_ label: String, _ value: Int, _ set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 2) {
            TextField(label, value: Binding(get: { value }, set: { set(max(1, $0)) }), format: .number)
                .labelsHidden()
                .frame(width: 38).multilineTextAlignment(.trailing)
            Text(label).font(.caption).foregroundStyle(.secondary).fixedSize()
        }
        .fixedSize()
    }
}

struct WeekdayToggles: View {
    let title: String
    @Binding var selection: [Int]

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 2) {
                ForEach(1...7, id: \.self) { d in
                    Toggle(Calendar.current.veryShortWeekdaySymbols[d - 1], isOn: Binding(
                        get: { selection.contains(d) },
                        set: { on in if on { selection.append(d) } else { selection.removeAll { $0 == d } } }))
                    .toggleStyle(.button)
                }
            }
        }
    }
}

/// Bundle IDs chosen from running apps, plus free typing.
struct AppListEditor: View {
    let title: String
    @Binding var bundleIDs: [String]
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            ForEach(bundleIDs, id: \.self) { id in
                HStack {
                    Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id)
                    Text(id).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { bundleIDs.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            HStack {
                Menu("Add a running app") {
                    ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
                        .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier!) {
                            if let id = app.bundleIdentifier, !bundleIDs.contains(id) { bundleIDs.append(id) }
                        }
                    }
                }
                .fixedSize()
                TextField("or a bundle ID", text: $typed).onSubmit {
                    if let t = typed.nilIfBlank, !bundleIDs.contains(t) { bundleIDs.append(t) }
                    typed = ""
                }
            }
        }
    }
}

struct IntegrationsSettings: View {
    let model: AppModel
    @State private var authorized = false
    @State private var shortcuts: [String] = []
    @State private var feedInput = ""
    @State private var feedStatus: [String: String] = [:]
    @State private var refresh = 0

    var body: some View {
        let s = model.settings
        let _ = refresh
        let calendars = authorized ? model.calendar.calendars() : []
        Form {
            Section("Google Calendar") {
                let google = calendars.filter(model.calendar.isGoogle)
                HStack {
                    Image(systemName: google.isEmpty ? "calendar.badge.plus" : "checkmark.circle.fill")
                        .foregroundStyle(google.isEmpty ? Color.secondary : Color.green)
                    Text(google.isEmpty ? "Not connected" : "\(google.count) Google calendar\(google.count == 1 ? "" : "s") connected")
                    Spacer()
                    Button(google.isEmpty ? "Add Google account…" : "Manage accounts…") { CalendarService.openInternetAccounts() }
                    if !authorized { Button("Allow access") { model.calendar.requestAccess { authorized = $0 } } }
                    else { Button { authorized = model.calendar.isAuthorized; refresh += 1 } label: { Image(systemName: "arrow.clockwise") }.help("Refresh") }
                }
                if google.isEmpty {
                    Text("Add your Google account in macOS (Internet Accounts › Google › Calendars on), then Refresh. Ascension can then import its events and save sessions to it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Or import with a private iCal address").font(.callout)
                    HStack {
                        TextField("https://calendar.google.com/calendar/ical/…/basic.ics", text: $feedInput)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addFeed)
                        Button("Add", action: addFeed).disabled(feedInput.nilIfBlank == nil)
                    }
                    ForEach(s.icalFeeds, id: \.self) { feed in
                        HStack {
                            Image(systemName: "link").foregroundStyle(.secondary)
                            Text(feed).lineLimit(1).truncationMode(.middle).font(.caption)
                            Spacer()
                            Text(feedStatus[feed] ?? "").font(.caption).foregroundStyle(.secondary)
                            Button { model.updateSettings { $0.icalFeeds.removeAll { $0 == feed } } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                        .task(id: feed) { feedStatus[feed] = await model.calendar.test(feed: feed) }
                    }
                    Text("Google Calendar › Settings › your calendar › Integrate calendar › Secret address in iCal format. Import only.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Calendars") {
                if !authorized {
                    Button("Allow calendar access") { model.calendar.requestAccess { authorized = $0 } }
                } else {
                    Picker("Save finished sessions to", selection: Binding(get: { s.calendarWriteBackID },
                                                                         set: { v in model.updateSettings { $0.calendarWriteBackID = v } })) {
                        Text("Don't save").tag(String?.none)
                        ForEach(calendars.filter(\.allowsContentModifications), id: \.calendarIdentifier) { c in
                            Text("\(c.title) · \(c.source.title)").tag(Optional(c.calendarIdentifier))
                        }
                    }
                    LabeledContent("Import events from") {
                        VStack(alignment: .leading) {
                            ForEach(calendars, id: \.calendarIdentifier) { c in
                                Toggle(isOn: Binding(get: { s.calendarImportIDs.contains(c.calendarIdentifier) }, set: { on in
                                    model.updateSettings {
                                        if on { $0.calendarImportIDs.append(c.calendarIdentifier) } else { $0.calendarImportIDs.removeAll { $0 == c.calendarIdentifier } }
                                    }
                                })) {
                                    HStack(spacing: 4) {
                                        Circle().fill(Color(nsColor: c.color)).frame(width: 8, height: 8)
                                        Text(c.title)
                                        Text(c.source.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Section("When a block starts") {
                shortcutPicker("Run Shortcut", \.startShortcut)
                AppListEditor(title: "Hide these apps", bundleIDs: Binding(get: { s.hideAppsOnStart }, set: { v in model.updateSettings { $0.hideAppsOnStart = v } }))
                AppListEditor(title: "Quit these apps", bundleIDs: Binding(get: { s.quitAppsOnStart }, set: { v in model.updateSettings { $0.quitAppsOnStart = v } }))
            }
            Section("When a block ends") {
                shortcutPicker("Run Shortcut", \.endShortcut)
                Text("e.g. set a Slack status").font(.caption).foregroundStyle(.secondary)
            }
            Section("Claude (MCP server)") {
                let path = Bundle.main.bundleURL.pathExtension == "app"
                    ? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/ascension-mcp").path
                    : "/Applications/Ascension.app/Contents/MacOS/ascension-mcp"
                let command = "claude mcp add --scope user ascension -- \"\(path)\""
                Text("Read-only access for Claude.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(2)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                }
                Text("Claude Desktop: add this path as an MCP server.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).seeThrough()
        .onAppear {
            authorized = model.calendar.isAuthorized
            shortcuts = Automations.installedShortcuts()
        }
    }

    private func addFeed() {
        guard let feed = feedInput.nilIfBlank, !model.settings.icalFeeds.contains(feed) else { return }
        model.updateSettings { $0.icalFeeds.append(feed) }
        feedInput = ""
    }

    private func shortcutPicker(_ title: String, _ key: WritableKeyPath<AppSettings, String?>) -> some View {
        Picker(title, selection: Binding(get: { model.settings[keyPath: key] }, set: { v in model.updateSettings { $0[keyPath: key] = v } })) {
            Text("None").tag(String?.none)
            ForEach(shortcuts, id: \.self) { Text($0).tag(Optional($0)) }
        }
    }
}

struct FocusToolsSettings: View {
    let model: AppModel
    @State private var site = ""

    var body: some View {
        let s = model.settings
        Form {
            Section("Floating mini-timer") {
                Toggle("Floating mini-timer",
                       isOn: Binding(get: { s.miniTimer }, set: { v in model.updateSettings { $0.miniTimer = v } }))
            }
            Section("Sounds and recordings") {
                LabeledContent("During work blocks") {
                    SoundPicker(model: model, choice: Binding(get: { model.defaultFocusSound },
                                                              set: { c in model.updateSettings { $0.focusSound = c.raw; $0.soundscape = nil } }),
                                blockMinutes: model.store.value(Int.self, forKey: WheelKeys.minutes) ?? 25)
                }
                LabeledContent("During breaks") {
                    SoundPicker(model: model, choice: Binding(get: { SoundChoice(s.breakSound) },
                                                              set: { c in model.updateSettings { $0.breakSound = c.raw } }),
                                blockMinutes: 5, noneLabel: "Silence")
                }
                Toggle("Loop recordings", isOn: Binding(get: { s.loopRecordings }, set: { v in model.updateSettings { $0.loopRecordings = v } }))
                Slider(value: Binding(get: { s.recordingVolume }, set: { v in
                    model.updateSettings { $0.recordingVolume = v }
                    if model.audio.duration != nil { model.audio.setVolume(v) }
                }), in: 0...1) { Text("Recording volume") }
                Slider(value: Binding(get: { s.soundscapeVolume }, set: { v in
                    model.updateSettings { $0.soundscapeVolume = v }
                    if model.audio.isPlaying, model.audio.duration == nil { model.audio.setVolume(v) }
                }), in: 0...1) { Text("Soundscape volume") }
                Text("Follows the timer. Folders pick the best-fitting track.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Recordings folder") {
                LabeledContent("Folder") {
                    Text(model.recordings.folder?.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "Not found")
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                LabeledContent("Found") {
                    Text("\(model.recordings.tracks.count) recordings in \(model.recordings.folders.count) folders")
                }
                HStack {
                    Button("Choose folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.prompt = "Use this folder"
                        NSApp.activate()
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        model.updateSettings { $0.recordingsFolder = url.path }
                        model.recordings.reload(chosen: url.path)
                    }
                    Button("Rescan") { model.recordings.reload(chosen: s.recordingsFolder) }
                    if let folder = model.recordings.folder {
                        Button("Show in Finder") { NSWorkspace.shared.open(folder) }
                    }
                }
                Text("Subfolders become categories.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Soft blocking") {
                Toggle("Soft blocking", isOn: Binding(get: { s.blockingEnabled }, set: { v in model.updateSettings { $0.blockingEnabled = v } }))
                AppListEditor(title: "Apps", bundleIDs: Binding(get: { s.blockedApps }, set: { v in model.updateSettings { $0.blockedApps = v } }))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sites")
                    ForEach(s.blockedSites, id: \.self) { site in
                        HStack {
                            Text(site)
                            Spacer()
                            Button { model.updateSettings { $0.blockedSites.removeAll { $0 == site } } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    TextField("Add a site, e.g. youtube.com", text: $site).onSubmit {
                        let host = site.lowercased().replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "www.", with: "")
                            .split(separator: "/").first.map(String.init) ?? ""
                        if !host.isEmpty, !s.blockedSites.contains(host) { model.updateSettings { $0.blockedSites.append(host) } }
                        site = ""
                    }
                }
                Text("You can always allow 5 minutes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).seeThrough()
    }
}

struct ActivitySettings: View {
    let model: AppModel
    @State private var trusted = FrontApp.accessibilityTrusted
    @State private var confirmDelete = false

    var body: some View {
        let s = model.settings
        let rules = model.store.onTaskRules()
        let tags = model.tags
        Form {
            Section("Automatic activity sampling") {
                Toggle("Record the front app", isOn: Binding(get: { s.activitySampling }, set: { v in model.updateSettings { $0.activitySampling = v } }))
                Toggle("Window titles and sites", isOn: Binding(get: { s.captureWindowTitles }, set: { v in
                    model.updateSettings { $0.captureWindowTitles = v }
                    if v, !FrontApp.accessibilityTrusted { FrontApp.promptForAccessibility() }
                }))
                .disabled(!s.activitySampling)
                if s.captureWindowTitles, !trusted {
                    HStack {
                        Text("Needs Accessibility permission.").foregroundStyle(.orange)
                        Button("Open System Settings") {
                            FrontApp.promptForAccessibility()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                        Button("Check again") { trusted = FrontApp.accessibilityTrusted }
                    }
                }
                Picker("Keep samples for", selection: Binding(get: { s.sampleRetentionDays }, set: { v in model.updateSettings { $0.sampleRetentionDays = v } })) {
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("1 year").tag(365)
                }
                Text("Stays on this Mac.").font(.caption).foregroundStyle(.secondary)
                Button("Delete all samples", role: .destructive) { confirmDelete = true }
            }
            Section("On-task apps and sites (for focus purity)") {
                if rules.isEmpty {
                    Text("Mark apps from a session's purity list.").foregroundStyle(.secondary)
                }
                ForEach(rules) { r in
                    HStack {
                        Image(systemName: r.onTask ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(r.onTask ? .green : .red)
                        Text(r.pattern)
                        Text(r.tagID.flatMap { tags.tag($0)?.name } ?? "all tags").foregroundStyle(.secondary)
                        Spacer()
                        Button { try? model.store.mark(pattern: r.pattern, tagID: r.tagID, onTask: nil) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped).seeThrough()
        .confirmationDialog("Delete every activity sample?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { try? model.store.deleteAllSamples() }
        }
    }
}

struct DataSettings: View {
    let model: AppModel
    @State private var confirm = false
    @State private var confirmText = ""

    var body: some View {
        Form {
            Section("Export") {
                HStack {
                    Button("Export JSON…") { model.export(csv: false) }
                    Button("Export sessions CSV…") { model.export(csv: true) }
                    Spacer()
                    Button("Show data folder") { NSWorkspace.shared.open(Store.defaultDirectory) }
                }
                Text("Stored only on this Mac. Daily backups kept 14 days.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Delete everything") {
                Text("Erases all data. Backups are kept.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("Type DELETE to confirm", text: $confirmText)
                    Button("Delete everything", role: .destructive) { confirm = true }.disabled(confirmText != "DELETE")
                }
            }
        }
        .formStyle(.grouped).seeThrough()
        .confirmationDialog("This can't be undone.", isPresented: $confirm) {
            Button("Delete everything", role: .destructive) {
                model.deleteEverything()
                confirmText = ""
            }
        }
    }
}
