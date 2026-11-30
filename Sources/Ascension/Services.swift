import AppKit
import ApplicationServices
import AscensionCore
import AVFoundation
import EventKit
import LocalAuthentication
import SwiftUI

// MARK: - Calendar

/// EventKit: import events as planned blocks, write finished sessions back.
final class CalendarService {
    private let eventStore = EKEventStore()

    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    /// Asked before and turned down: only System Settings can change it now.
    var isDenied: Bool { [.denied, .restricted].contains(EKEventStore.authorizationStatus(for: .event)) }

    func requestAccess(_ done: @escaping @MainActor (Bool) -> Void) {
        eventStore.requestFullAccessToEvents { @Sendable granted, _ in
            Task { @MainActor in
                self.eventStore.reset()  // pick up the calendars that just became visible
                done(granted)
            }
        }
    }

    static func openCalendarPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Every event for the day from the chosen Mac calendars and the iCal links and files, as one list.
    func dayEvents(in interval: DateInterval, settings: AppSettings) async -> [CalendarEvent] {
        var all = events(in: interval, calendarIDs: settings.calendarImportIDs).map { e in
            CalendarEvent(id: (e.eventIdentifier ?? UUID().uuidString) + "@" + String(Int(e.startDate.timeIntervalSince1970)),
                          title: e.title ?? "", start: e.startDate, end: e.endDate,
                          colorHex: e.calendar.map { $0.color.hexString } ?? "#8E8E93",
                          source: e.calendar?.title ?? "")
        }
        for feed in settings.icalFeeds {
            guard let text = await feedText(feed) else { continue }
            all += ICalendar.events(in: text, range: interval).map {
                CalendarEvent(id: $0.uid, title: $0.title, start: $0.start, end: $0.end, colorHex: "#00F2FE",
                              source: Self.feedName(feed))
            }
        }
        return all.sorted { $0.start < $1.start }
    }

    // MARK: .ics files

    static var filesDirectory: URL { Store.defaultDirectory.appendingPathComponent("Calendars", isDirectory: true) }

    /// Copies an exported .ics into Ascension's folder and returns the address to keep in `icalFeeds`.
    func importFile(_ url: URL) throws -> String {
        let text = try String(contentsOf: url, encoding: .utf8)
        guard text.contains("BEGIN:VCALENDAR") else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: Self.filesDirectory, withIntermediateDirectories: true)
        let dest = Self.filesDirectory.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        try text.write(to: dest, atomically: true, encoding: .utf8)
        feedCache[dest.absoluteString] = nil
        return dest.absoluteString
    }

    /// "Work.ics", or "calendar.google.com" for a link.
    static func feedName(_ feed: String) -> String {
        guard let url = URL(string: feed) else { return feed }
        if url.isFileURL { return url.lastPathComponent }
        return url.host() ?? feed
    }

    static func isFile(_ feed: String) -> Bool { URL(string: feed)?.isFileURL == true }

    func calendars() -> [EKCalendar] {
        isAuthorized ? eventStore.calendars(for: .event).sorted { $0.title < $1.title } : []
    }

    func events(in interval: DateInterval, calendarIDs: [String]) -> [EKEvent] {
        guard isAuthorized else { return [] }
        let cals = eventStore.calendars(for: .event).filter { calendarIDs.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { return [] }
        let predicate = eventStore.predicateForEvents(withStart: interval.start, end: interval.end, calendars: cals)
        return eventStore.events(matching: predicate).filter { !$0.isAllDay }
    }

    /// Title of the event happening now in any imported calendar or iCal feed, for tag suggestions.
    func currentEventTitle(calendarIDs: [String], now: Date = Date()) -> String? {
        let window = DateInterval(start: now.addingTimeInterval(-60), end: now.addingTimeInterval(60))
        return events(in: window, calendarIDs: calendarIDs).first?.title
            ?? cachedFeedEvents(in: window).first?.title
    }

    // MARK: iCal feeds (Google Calendar's private address, Outlook, iCloud public calendars…)

    private var feedCache: [String: (fetched: Date, text: String)] = [:]

    /// Downloads feeds (cached for 10 minutes) and returns their events in `range`.
    func feedEvents(urls: [String], in range: DateInterval) async -> [ICalEvent] {
        var all: [ICalEvent] = []
        for raw in urls {
            guard let text = await feedText(raw) else { continue }
            all += ICalendar.events(in: text, range: range)
        }
        return all.sorted { $0.start < $1.start }
    }

    /// Checks a feed: the number of events in the next 7 days, or an error message.
    func test(feed raw: String) async -> String {
        feedCache[raw] = nil
        guard let text = await feedText(raw) else { return "Couldn't download it. Check the address." }
        guard text.contains("BEGIN:VCALENDAR") else { return "That address isn't an iCal feed." }
        let n = ICalendar.events(in: text, range: DateInterval(start: Date(), duration: 7 * 86400)).count
        return "Connected · \(n) event\(n == 1 ? "" : "s") in the next 7 days"
    }

    private func cachedFeedEvents(in range: DateInterval) -> [ICalEvent] {
        feedCache.values.flatMap { ICalendar.events(in: $0.text, range: range) }
    }

    private func feedText(_ raw: String) async -> String? {
        if let c = feedCache[raw], Date().timeIntervalSince(c.fetched) < 600 { return c.text }
        if let url = URL(string: raw), url.isFileURL {
            let text = try? String(contentsOf: url, encoding: .utf8)
            if let text { feedCache[raw] = (Date(), text) }
            return text
        }
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "webcal://", with: "https://")
        guard let url = URL(string: address), url.scheme == "https" || url.scheme == "http",
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
              let text = String(data: data, encoding: .utf8) else { return nil }
        feedCache[raw] = (Date(), text)
        return text
    }

    /// Calendars that sync with a Google account added in macOS.
    func isGoogle(_ cal: EKCalendar) -> Bool {
        let s = (cal.source.title + " " + cal.source.sourceIdentifier).lowercased()
        return s.contains("google") || s.contains("gmail")
    }

    static func openInternetAccounts() {
        let urls = ["x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension",
                    "x-apple.systempreferences:com.apple.preferences.internetaccounts"]
        for u in urls { if let url = URL(string: u), NSWorkspace.shared.open(url) { return } }
    }

    /// Saves a finished session as an event, so the calendar shows what actually happened.
    func writeBack(session: Session, title: String, workMinutes: Double, calendarID: String) {
        guard isAuthorized, let cal = eventStore.calendar(withIdentifier: calendarID), let end = session.end else { return }
        let event = EKEvent(eventStore: eventStore)
        event.calendar = cal
        event.title = title
        event.startDate = session.start
        event.endDate = end
        var notes = ["\(Int(workMinutes.rounded())) min focused · \(session.outcome.rawValue)"]
        if let f = session.focus { notes.append("Focus \(f)/5") }
        if let r = session.reflection { notes.append(r) }
        event.notes = notes.joined(separator: "\n")
        try? eventStore.save(event, span: .thisEvent)
    }
}

// MARK: - Automations

/// Start/end automations: run a Shortcut (which can also set a Slack status), hide or quit apps.
enum Automations {
    static func runShortcut(_ name: String?) {
        guard let name = name?.nilIfBlank else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["run", name]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    static func sessionStarted(_ settings: AppSettings) {
        runShortcut(settings.startShortcut)
        for id in settings.hideAppsOnStart {
            NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.hide() }
        }
        for id in settings.quitAppsOnStart {
            NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
        }
    }

    static func sessionEnded(_ settings: AppSettings) { runShortcut(settings.endShortcut) }

    static func installedShortcuts() -> [String] {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["list"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
    }
}

// MARK: - Front app, window title and browser URL

enum FrontApp {
    static let browsers: [String: String] = [
        "com.apple.Safari": "tell application \"Safari\" to return URL of front document",
        "com.google.Chrome": "tell application \"Google Chrome\" to return URL of active tab of front window",
        "com.brave.Browser": "tell application \"Brave Browser\" to return URL of active tab of front window",
        "com.microsoft.edgemac": "tell application \"Microsoft Edge\" to return URL of active tab of front window",
        "company.thebrowser.Browser": "tell application \"Arc\" to return URL of active tab of front window",
    ]

    static var accessibilityTrusted: Bool { AXIsProcessTrusted() }

    static func promptForAccessibility() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func windowTitle(pid: pid_t) -> String? {
        guard accessibilityTrusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title)
        return (title as? String)?.nilIfBlank
    }

    static func browserURL(bundleID: String) -> String? {
        guard let source = browsers[bundleID], let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? result.stringValue?.nilIfBlank : nil
    }

    static func host(of url: String?) -> String? {
        url.flatMap { URL(string: $0)?.host() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }
}

/// Opt-in sampling of the frontmost app every 5 seconds (window titles and URLs only with permission).
final class ActivitySampler {
    private var timer: Timer?
    private var lastTick: Date?
    private(set) var isRunning = false
    var sessionProvider: () -> UUID? = { nil }
    var store: Store?

    func update(enabled: Bool) {
        if enabled, timer == nil {
            lastTick = Date()
            let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            t.tolerance = 1
            RunLoop.main.add(t, forMode: .common)
            timer = t
            isRunning = true
        } else if !enabled {
            timer?.invalidate()
            timer = nil
            isRunning = false
        }
    }

    private func tick() {
        let now = Date()
        let seconds = min(10, now.timeIntervalSince(lastTick ?? now))
        lastTick = now
        guard let store, let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
              seconds > 0 else { return }
        let settings = store.settings
        var title: String?, url: String?
        if settings.captureWindowTitles {
            title = FrontApp.windowTitle(pid: app.processIdentifier)
            url = FrontApp.browserURL(bundleID: bundleID)
        }
        try? store.insert(ActivitySample(at: now, seconds: seconds, bundleID: bundleID, appName: app.localizedName ?? bundleID,
                                         windowTitle: title, url: url, sessionID: sessionProvider()))
    }
}

// MARK: - Soft blocking

/// During a work block, hides blocked apps and covers blocked sites. Soft by design: you can always allow 5 minutes.
final class SoftBlocker {
    var isFocusing: () -> Bool = { false }
    var settings: () -> AppSettings = { AppSettings() }
    private var allowedUntil: [String: Date] = [:]
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private let cover = PanelController()

    func update() {
        cover.theme = settings
        let active = settings().blockingEnabled && isFocusing()
        if active, observer == nil {
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
            check()
        } else if !active, observer != nil {
            observer.map(NSWorkspace.shared.notificationCenter.removeObserver)
            observer = nil
            timer?.invalidate()
            timer = nil
            cover.close()
        }
    }

    private func allowed(_ key: String) -> Bool { (allowedUntil[key] ?? .distantPast) > Date() }

    private func check() {
        guard isFocusing(), let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return }
        let s = settings()
        if s.blockedApps.contains(id), !allowed(id) {
            app.hide()
            show(name: app.localizedName ?? id, key: id, app: nil)
            return
        }
        if FrontApp.browsers[id] != nil, !s.blockedSites.isEmpty,
           let host = FrontApp.host(of: FrontApp.browserURL(bundleID: id)),
           let site = s.blockedSites.first(where: { host == $0 || host.hasSuffix("." + $0) }), !allowed(site) {
            show(name: site, key: site, app: app)
        }
    }

    private func show(name: String, key: String, app: NSRunningApplication?) {
        guard !cover.isShowing else { return }
        cover.show(BlockedView(name: name, onBack: { [weak self] in
            app?.hide()
            self?.cover.close()
        }, onAllow: { [weak self] in
            self?.allowedUntil[key] = Date().addingTimeInterval(5 * 60)
            self?.cover.close()
        }))
    }
}

private struct BlockedView: View {
    let name: String
    var onBack: () -> Void
    var onAllow: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "hand.raised.fill").font(.system(size: 34)).foregroundStyle(.orange)
            Text("\(name) is blocked during this block").font(.title3.weight(.semibold))
            Text("You chose to keep it out of focus time.").foregroundStyle(.secondary)
            HStack {
                Button("Allow 5 minutes", action: onAllow)
                Button("Back to work", action: onBack).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Soundscapes

/// Offline, generated soundscapes: no audio files, nothing streamed.
final class Soundscape {
    enum Kind: String, CaseIterable, Identifiable {
        case brown = "Brown noise", pink = "Pink noise", rain = "Rain", white = "White noise"
        var id: String { rawValue }
    }

    private var engine: AVAudioEngine?
    private let generator = NoiseGenerator()
    private(set) var playing: Kind?

    func play(_ kind: Kind, volume: Double) {
        generator.kind = kind
        engine?.mainMixerNode.outputVolume = Float(volume)
        playing = kind
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        let format = engine.outputNode.inputFormat(forBus: 0)
        let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)!
        let gen = generator
        gen.sampleRate = format.sampleRate
        let node = AVAudioSourceNode(format: mono) { @Sendable _, _, frameCount, bufferList -> OSStatus in
            gen.render(frameCount: Int(frameCount), into: UnsafeMutableAudioBufferListPointer(bufferList))
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: mono)
        engine.mainMixerNode.outputVolume = Float(volume)
        do { try engine.start() } catch { return }
        self.engine = engine
    }

    func setVolume(_ v: Double) { engine?.mainMixerNode.outputVolume = Float(v) }

    func stop() {
        engine?.stop()
        engine = nil
        playing = nil
    }
}

/// Runs on the audio thread; only plain numeric state.
nonisolated private final class NoiseGenerator: @unchecked Sendable {
    var kind: Soundscape.Kind = .brown
    var sampleRate = 44100.0
    private var brown: Float = 0
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
    private var drop: Float = 0
    private var lowpass: Float = 0

    func render(frameCount: Int, into buffers: UnsafeMutableAudioBufferListPointer) {
        for buffer in buffers {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for i in 0..<frameCount { data[i] = next() }
        }
    }

    private func next() -> Float {
        let white = Float.random(in: -1...1)
        switch kind {
        case .white:
            return white * 0.25
        case .brown:
            brown = (brown + 0.02 * white) / 1.02
            return brown * 3.0
        case .pink, .rain:
            b0 = 0.99886 * b0 + white * 0.0555179; b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520; b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522; b5 = -0.7616 * b5 - white * 0.0168980
            let pink = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362) * 0.08
            b6 = white * 0.115926
            guard kind == .rain else { return pink }
            // Rain: softened pink noise plus sparse, quickly decaying droplets.
            lowpass += 0.25 * (pink - lowpass)
            if Float.random(in: 0...1) < Float(18 / sampleRate) { drop = Float.random(in: 0.2...0.6) }
            drop *= 0.993
            return lowpass * 1.4 + white * drop * 0.5
        }
    }
}

// MARK: - Journal lock

/// Touch ID (or password) before the journal opens; stays unlocked for 10 minutes.
final class JournalLock {
    private var unlockedUntil = Date.distantPast

    var isUnlocked: Bool { unlockedUntil > Date() }

    func lock() { unlockedUntil = .distantPast }

    func unlock(_ done: @escaping @MainActor (Bool) -> Void) {
        let context = LAContext()
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "open your journal") { @Sendable ok, _ in
            Task { @MainActor [weak self] in
                if ok { self?.unlockedUntil = Date().addingTimeInterval(600) }
                done(ok)
            }
        }
    }
}

// MARK: - Floating mini-timer

/// A hosting view the window can be dragged by (buttons still get their clicks).
private final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A floating panel you can drag from anywhere. Clicks still reach its buttons; once the pointer
/// moves more than a few points the panel follows it instead, and any button press is cancelled.
final class DraggablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private var down: NSEvent?
    private var grab: NSPoint?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            down = event
            grab = nil
            super.sendEvent(event)
        case .leftMouseDragged:
            if grab == nil, let d = down,
               hypot(event.locationInWindow.x - d.locationInWindow.x, event.locationInWindow.y - d.locationInWindow.y) > 3 {
                grab = d.locationInWindow
                cancelPress()
            }
            if let g = grab { move(to: event, grab: g) } else { super.sendEvent(event) }
        case .leftMouseUp:
            if grab != nil {
                grab = nil
                down = nil
                if let name = frameAutosaveName.nilIfBlank { saveFrame(usingName: name) }
            } else {
                super.sendEvent(event)
            }
        default:
            super.sendEvent(event)
        }
    }

    private func move(to event: NSEvent, grab g: NSPoint) {
        let mouse = convertPoint(toScreen: event.locationInWindow)
        var origin = NSPoint(x: mouse.x - g.x, y: mouse.y - g.y)
        // Keep at least part of it on screen.
        if let f = (screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, f.minX - frame.width + 40), f.maxX - 40)
            origin.y = min(max(origin.y, f.minY), f.maxY - frame.height)
        }
        setFrameOrigin(origin)
    }

    /// A release far outside, so a button that saw the mouse-down doesn't fire.
    private func cancelPress() {
        if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 0) {
            super.sendEvent(up)
        }
    }
}

/// A small timer that floats above every Space and full-screen app without taking focus.
/// Shown whenever it's switched on; drag it anywhere and it stays there.
final class MiniTimerController {
    private(set) var panel: NSPanel?

    func update(visible: Bool, model: AppModel) {
        if visible, panel == nil {
            let host = DraggableHostingView(rootView: MiniTimerView(model: model))
            host.sizingOptions = [.intrinsicContentSize]
            let p = DraggablePanel(contentRect: CGRect(x: 0, y: 0, width: 220, height: 44),
                                  styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.contentView = host
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.becomesKeyOnlyIfNeeded = true
            p.isReleasedWhenClosed = false
            p.setContentSize(host.fittingSize)
            if !p.setFrameUsingName("AscensionMiniTimer"), let screen = NSScreen.main {
                let f = screen.visibleFrame
                p.setFrameOrigin(NSPoint(x: f.maxX - p.frame.width - 24, y: f.maxY - p.frame.height - 12))
            }
            p.setFrameAutosaveName("AscensionMiniTimer")
            p.orderFrontRegardless()
            panel = p
        } else if !visible, let p = panel {
            p.saveFrame(usingName: "AscensionMiniTimer")
            p.orderOut(nil)
            panel = nil
        }
    }
}

struct MiniTimerView: View {
    let model: AppModel

    var body: some View {
        let ocean = model.settings.oceanTheme
        HStack(spacing: 10) {
            if let a = model.engine.active {
                Circle().fill(a.isOnBreak ? Color.green : Color(hex: model.currentTag?.colorHex ?? "#007AFF"))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(clock(a)).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(caption(a)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                if a.isReflecting {
                    button("play.fill", "Start break", model.reflectionDone)
                } else if a.isOnBreak {
                    if model.runPlan != nil { button("play.fill", "Start next round", model.endBreak) }
                    else { button("forward.end.fill", "End break", model.endBreakOnly) }
                } else {
                    button(a.isPaused ? "play.fill" : "pause.fill", a.isPaused ? "Resume" : "Pause", model.togglePause)
                    button("stop.fill", "Stop", model.stop)
                }
            } else {
                Image(systemName: "mountain.2.fill").foregroundStyle(.secondary)
                let minutes = model.store.value(Int.self, forKey: WheelKeys.minutes) ?? 25
                let flow = model.store.value(Bool.self, forKey: WheelKeys.flow) ?? false
                Text(flow ? "Flow" : "\(minutes) min").font(.system(size: 15, weight: .semibold, design: .rounded))
                button("play.fill", "Start session") {
                    model.startRun(focusMinutes: minutes, breakMinutes: model.store.value(Int.self, forKey: WheelKeys.breakMinutes) ?? 5,
                                   rounds: model.store.value(Int.self, forKey: WheelKeys.rounds) ?? 1, flow: flow)
                }
            }
            Spacer(minLength: 0)
            button("xmark", "Hide the mini-timer") { model.updateSettings { $0.miniTimer = false } }
                .opacity(0.6)
        }
        // A fixed size keeps the window steady as the content changes.
        .frame(width: 212, height: 34)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background {
            if ocean {
                Capsule().fill(Ocean.abyss.opacity(0.92))
                    .overlay(Capsule().strokeBorder(Ocean.glow.opacity(0.5), lineWidth: 1))
            } else {
                Capsule().fill(.regularMaterial)
            }
        }
        .environment(\.colorScheme, ocean ? .dark : .light)
        .tint(ocean ? Ocean.glow : .accentColor)
        .contentShape(Capsule())
        .onHover { inside in if inside { NSCursor.openHand.set() } else { NSCursor.arrow.set() } }
        .fixedSize()
        .padding(6)
    }

    private func button(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func clock(_ a: ActiveTimer) -> String {
        let e = model.engine, now = model.now
        if a.isReflecting { return "Done" }
        if a.isOnBreak {
            let r = e.breakRemaining(now: now) ?? 0
            return r >= 0 ? Fmt.clock(r) : "Ready"
        }
        if let r = e.workRemaining(now: now) { return r >= 0 ? Fmt.clock(r) : "+" + Fmt.clock(r) }
        return Fmt.clock(e.workSeconds(now: now))
    }

    private func caption(_ a: ActiveTimer) -> String {
        if a.isReflecting { return "Rate your block" }
        if a.isOnBreak {
            if (model.engine.breakRemaining(now: model.now) ?? 0) < 0 { return "Break over · press ▶" }
            return model.roundLabel.map { "Break · " + $0 } ?? "Break"
        }
        if a.isPaused { return "Paused" }
        return model.roundLabel ?? model.tags.names(model.engine.session?.allTagIDs ?? []).nilIfBlank ?? "Focus"
    }
}
