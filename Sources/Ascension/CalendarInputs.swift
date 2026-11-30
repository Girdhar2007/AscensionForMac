import AppKit
import AscensionCore
import SwiftUI
import UniformTypeIdentifiers

/// One event from any calendar source, ready to show on the plan.
struct CalendarEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var colorHex: String
    var source: String
}

/// Calendars as inputs to the plan: Mac calendars (Google, iCloud, Outlook accounts added in macOS),
/// a private iCal link, or an .ics file dropped in.
struct CalendarSourcesCard: View {
    let model: AppModel
    @State private var authorized = false
    @State private var denied = false
    @State private var addingLink = false
    @State private var linkInput = ""
    @State private var message: String?
    @State private var dropTargeted = false

    var body: some View {
        let s = model.settings
        let calendars = authorized ? model.calendar.calendars() : []
        let connected = authorized || !s.icalFeeds.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Calendars", systemImage: "calendar").font(.headline)
                Spacer()
                if connected { addMenu }
            }
            if !connected {
                HStack(spacing: 10) {
                    option("Mac Calendar", detail: "Google · iCloud · Outlook", icon: "calendar", action: connectMac)
                    option("Link", detail: "Paste an iCal address", icon: "link") { addingLink = true }
                    option("File", detail: "Open or drop an .ics", icon: "doc.badge.plus", action: chooseFile)
                }
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(calendars, id: \.calendarIdentifier) { c in
                        let on = s.calendarImportIDs.contains(c.calendarIdentifier)
                        Button { toggle(c.calendarIdentifier) } label: {
                            chip(c.title, color: Color(nsColor: c.color), on: on)
                        }
                        .buttonStyle(.plain)
                        .help(on ? "Showing · click to hide" : "Hidden · click to show")
                    }
                    ForEach(s.icalFeeds, id: \.self) { feed in
                        HStack(spacing: 4) {
                            Image(systemName: CalendarService.isFile(feed) ? "doc" : "link").font(.caption)
                            Text(CalendarService.feedName(feed)).lineLimit(1)
                            Button { remove(feed) } label: { Image(systemName: "xmark").font(.caption2) }
                                .buttonStyle(.borderless)
                                .help("Remove")
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                    }
                }
                if !authorized {
                    Button { connectMac() } label: { Label("Add Mac Calendar", systemImage: "plus") }
                        .buttonStyle(.borderless).font(.callout)
                } else if calendars.isEmpty {
                    Button("Add a Google account…") { CalendarService.openInternetAccounts() }
                        .buttonStyle(.borderless).font(.callout)
                }
            }
            if denied {
                HStack {
                    Text("Calendar access is off.").font(.callout).foregroundStyle(.secondary)
                    Button("Open Privacy settings") { CalendarService.openCalendarPrivacy() }.buttonStyle(.borderless)
                }
            }
            if addingLink {
                HStack {
                    TextField("https://calendar.google.com/calendar/ical/…/basic.ics", text: $linkInput)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addLink)
                    Button("Add", action: addLink).disabled(linkInput.nilIfBlank == nil)
                    Button { addingLink = false; linkInput = "" } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                Text("Google Calendar › Settings › your calendar › Secret address in iCal format")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
            .opacity(dropTargeted ? 1 : 0))
        .dropDestination(for: URL.self) { urls, _ in importFiles(urls) } isTargeted: { dropTargeted = $0 }
        .onAppear {
            authorized = model.calendar.isAuthorized
            denied = model.calendar.isDenied
        }
    }

    private var addMenu: some View {
        Menu {
            if !authorized { Button("Mac Calendar", action: connectMac) }
            Button("Google account…") { CalendarService.openInternetAccounts() }
            Button("iCal link…") { addingLink = true }
            Button(".ics file…", action: chooseFile)
        } label: { Image(systemName: "plus") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Add a calendar")
    }

    private func option(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title2).foregroundStyle(Color.accentColor)
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 86)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardBackground(0.3, cornerRadius: 10)
    }

    private func chip(_ title: String, color: Color, on: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(on ? color.opacity(0.22) : Color.secondary.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(on ? color.opacity(0.7) : .clear))
        .opacity(on ? 1 : 0.55)
    }

    // MARK: Actions

    private func connectMac() {
        if model.calendar.isDenied { denied = true; return }
        model.calendar.requestAccess { granted in
            authorized = granted
            denied = !granted
            // First connection: show every calendar; tap one to hide it.
            if granted, model.settings.calendarImportIDs.isEmpty {
                let ids = model.calendar.calendars().map(\.calendarIdentifier)
                model.updateSettings { $0.calendarImportIDs = ids }
            }
        }
    }

    private func toggle(_ id: String) {
        model.updateSettings {
            if $0.calendarImportIDs.contains(id) { $0.calendarImportIDs.removeAll { $0 == id } } else { $0.calendarImportIDs.append(id) }
        }
    }

    private func addLink() {
        guard let link = linkInput.nilIfBlank?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        message = "Checking…"
        Task {
            let status = await model.calendar.test(feed: link)
            if status.hasPrefix("Connected") {
                model.updateSettings { if !$0.icalFeeds.contains(link) { $0.icalFeeds.append(link) } }
                linkInput = ""
                addingLink = false
            }
            message = status
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ics") ?? .data]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        _ = importFiles(panel.urls)
    }

    private func importFiles(_ urls: [URL]) -> Bool {
        var added = 0
        for url in urls where url.pathExtension.lowercased() == "ics" {
            guard let address = try? model.calendar.importFile(url) else { continue }
            model.updateSettings { if !$0.icalFeeds.contains(address) { $0.icalFeeds.append(address) } }
            added += 1
        }
        message = added > 0 ? "Added \(added) file\(added == 1 ? "" : "s")" : "Only .ics calendar files can be added."
        return added > 0
    }

    private func remove(_ feed: String) {
        model.updateSettings { $0.icalFeeds.removeAll { $0 == feed } }
        if let url = URL(string: feed), url.isFileURL { try? FileManager.default.removeItem(at: url) }
    }
}

/// The day's calendar events, each one a click away from becoming a planned focus block.
struct CalendarEventsList: View {
    let events: [CalendarEvent]
    let planned: [PlannedBlock]
    var onPlan: ([CalendarEvent]) -> Void

    var body: some View {
        let plannedIDs = Set(planned.compactMap(\.calendarEventID))
        let open = events.filter { !plannedIDs.contains($0.id) }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("From your calendar").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if open.count > 1 {
                    Button("Plan all") { onPlan(open) }.buttonStyle(.borderless).font(.callout)
                }
            }
            ForEach(events) { e in
                let done = plannedIDs.contains(e.id)
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: e.colorHex)).frame(width: 4, height: 22)
                    Text("\(Fmt.time(e.start))–\(Fmt.time(e.end))").monospacedDigit().frame(width: 130, alignment: .leading)
                    Text(e.title.nilIfBlank ?? "Busy").lineLimit(1)
                    Spacer()
                    if done {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Planned")
                    } else {
                        Button { onPlan([e]) } label: { Image(systemName: "plus.circle") }
                            .buttonStyle(.borderless)
                            .help("Plan as a focus block")
                    }
                }
                .foregroundStyle(done ? .secondary : .primary)
            }
        }
    }
}
