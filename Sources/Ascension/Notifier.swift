import AscensionCore
import Foundation
import UserNotifications

/// End-of-interval alerts, scheduled ahead of time so they fire on time even
/// if the app is busy or the Mac was asleep.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Action: String {
        case startBreak, extend, end, startNext, extendBreak, resume, startGoal, openJournal
    }

    enum ID {
        static let workEnd = "work-end", breakEnd = "break-end", longPause = "long-pause"
        static let goal = "goal-", shutdown = "shutdown-", morning = "morning-"
    }

    /// (action identifier, request identifier)
    var onResponse: ((String, String) -> Void)?

    /// "goal-<uuid>-<weekday>" → the goal's id.
    static func goalID(from request: String) -> UUID? {
        guard request.hasPrefix(ID.goal) else { return nil }
        return UUID(uuidString: String(request.dropFirst(ID.goal.count).prefix(36)))
    }

    /// UserNotifications needs a real .app bundle; `swift run` builds don't have one.
    let isAvailable = Bundle.main.bundleURL.pathExtension == "app"

    private var center: UNUserNotificationCenter? { isAvailable ? .current() : nil }

    func setUp() {
        guard let center else { return }
        center.delegate = self
        func action(_ a: Action, _ title: String) -> UNNotificationAction {
            UNNotificationAction(identifier: a.rawValue, title: title, options: [])
        }
        center.setNotificationCategories([
            UNNotificationCategory(identifier: ID.workEnd,
                                   actions: [action(.startBreak, "Start break"), action(.extend, "+5 min"), action(.end, "End")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: ID.breakEnd,
                                   actions: [action(.startNext, "Start focus"), action(.extendBreak, "+5 min"), action(.end, "End")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: ID.longPause,
                                   actions: [action(.resume, "Resume"), action(.end, "End session")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: ID.goal, actions: [action(.startGoal, "Start the block")], intentIdentifiers: []),
            UNNotificationCategory(identifier: ID.shutdown, actions: [action(.openJournal, "Start shutdown")], intentIdentifiers: []),
            UNNotificationCategory(identifier: ID.morning, actions: [action(.openJournal, "Set intention")], intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Re-plans pending alerts from the engine's current state.
    func sync(engine: TimerEngine, settings: AppSettings, tagName: String?) {
        guard let center else { return }
        center.removePendingNotificationRequests(withIdentifiers: [ID.workEnd, ID.breakEnd, ID.longPause])
        let now = Date()
        if let end = engine.projectedWorkEnd(now: now) {
            schedule(ID.workEnd, at: end, title: "Time's up" + (tagName.map { " · \($0)" } ?? ""),
                     body: engine.session?.intention.isEmpty == false ? "Done: \(engine.session!.intention)?" : "Take a break, add 5 minutes or keep going.",
                     sound: settings.playSound)
        }
        if let end = engine.projectedBreakEnd(now: now) {
            schedule(ID.breakEnd, at: end, title: "Break's over", body: "Ready to focus? Press Start when you are.",
                     sound: settings.playSound)
        }
        if let pausedAt = engine.active?.pausedAt {
            let at = pausedAt.addingTimeInterval(Double(settings.longPauseMinutes * 60))
            if at > now {
                schedule(ID.longPause, at: at, title: "Still paused",
                         body: "Paused \(settings.longPauseMinutes) minutes. Resume or end the session?", sound: false)
            }
        }
    }

    /// Weekly repeating reminders: goal if-then cues, the shutdown ritual and the morning intention.
    func syncReminders(goals: [Goal], settings: AppSettings) {
        guard let center else { return }
        Task { @MainActor in
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: pending.filter {
                $0.hasPrefix(ID.goal) || $0.hasPrefix(ID.shutdown) || $0.hasPrefix(ID.morning)
            })
            for g in goals where g.status == .active {
                guard let r = g.reminder else { continue }
                for day in r.weekdays {
                    repeating("\(ID.goal)\(g.id.uuidString)-\(day)", category: ID.goal, weekday: day, minutes: r.minutes,
                              title: g.title, body: g.ifThenPlan.nilIfBlank ?? "Time for your planned block.")
                }
            }
            if let m = settings.shutdownReminderMinutes {
                for day in 1...7 where !settings.restDays.contains(day) {
                    repeating("\(ID.shutdown)\(day)", category: ID.shutdown, weekday: day, minutes: m,
                              title: "Shut down the day", body: "Review today, write three lines, plan tomorrow's first block.")
                }
            }
            if let m = settings.morningReminderMinutes {
                for day in 1...7 where !settings.restDays.contains(day) {
                    repeating("\(ID.morning)\(day)", category: ID.morning, weekday: day, minutes: m,
                              title: "Good morning", body: "One line for today, and today's top 3.")
                }
            }
        }
    }

    private func repeating(_ id: String, category: String, weekday: Int, minutes: Int, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: (minutes / 60) % 24, minute: minutes % 60, weekday: weekday), repeats: true)
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private func schedule(_ id: String, at date: Date, title: String, body: String, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = id
        content.interruptionLevel = .timeSensitive
        if sound { content.sound = .default }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let request = response.notification.request.identifier
        await MainActor.run { onResponse?(action, request) }
    }
}
