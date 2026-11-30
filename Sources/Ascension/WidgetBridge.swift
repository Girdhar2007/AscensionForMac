import AscensionCore
import AscensionWidgetUI
import Foundation
import WidgetKit

/// Keeps the desktop widget current: rebuilds the insights snapshot after changes and
/// writes it (and reloads the widget) only when what it shows has changed.
final class WidgetBridge {
    private var lastWritten: Data?
    private var pending: Task<Void, Never>?

    static var dataFolder: String { Store.defaultDirectory.lastPathComponent }

    func schedule(_ model: AppModel, after delay: Double = 1.5) {
        pending?.cancel()
        pending = Task { [weak self, weak model] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let model else { return }
            self.update(model)
        }
    }

    func update(_ model: AppModel) {
        // While a block runs the widget counts the clock itself, so the totals only need refreshing every 5 minutes.
        var now = Date()
        if model.engine.active != nil { now = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.down) * 300) }
        var snap = Self.snapshot(model, now: now)
        let comparable = snap.encoded()
        guard comparable != lastWritten else { return }
        lastWritten = comparable
        snap.generatedAt = Date()
        let url = InsightsSnapshot.fileURL(dataFolder: Self.dataFolder)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? snap.encoded().write(to: url, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func snapshot(_ model: AppModel, now: Date) -> InsightsSnapshot {
        let store = model.store, settings = model.settings, clock = model.clock, tags = model.tags
        let today = clock.dayDate(for: now)
        let days: [Date] = (0..<28).reversed().map { clock.addingDays(-$0, to: today) }
        let range = DateInterval(start: clock.interval(forDay: days[0]).start, end: clock.interval(forDay: today).end)
        let activity = store.activity(in: range)
        let stats = Insights.dailyStats(days: days, activity: activity, settings: settings, clock: clock, now: now)
        let interval = clock.interval(forDay: today)
        let sum = Metrics.summary(interval: interval, workingWindow: clock.workingWindow(forDay: today, settings: settings),
                                  sessions: activity.sessions, segments: activity.segments,
                                  interruptions: activity.interruptions, settings: settings, now: now)

        let week = stats.suffix(7).map {
            InsightsSnapshot.Day(label: String($0.day.formatted(.dateTime.weekday(.abbreviated)).prefix(1)), seconds: $0.focusSeconds, isToday: $0.day == today)
        }
        let previous = stats.dropLast().suffix(7).map(\.focusSeconds)
        let average = previous.reduce(0, +) > 0 ? previous.reduce(0, +) / Double(previous.count) : 0

        var streak = 0
        var counting = stats.reversed().drop { $0.day == today && $0.focusSeconds == 0 }.makeIterator()
        while let s = counting.next(), s.focusSeconds > 0 { streak += 1 }

        var byRoot: [UUID?: Double] = [:]
        for (id, seconds) in sum.secondsByTag { byRoot[Metrics.rootTagID(id, tags: tags), default: 0] += seconds }
        let slices = byRoot.filter { $0.value >= 60 }.sorted { $0.value > $1.value }.prefix(4).map { id, seconds in
            let tag = tags.tag(id)
            return InsightsSnapshot.Slice(name: tag?.name ?? "No tag", colorHex: tag?.colorHex ?? "#8E8E93", seconds: seconds)
        }

        let goals = store.goals().filter { $0.status == .active }.prefix(3).map { g in
            let p = store.progress(of: g, now: now)
            let fraction = g.kind == .milestone ? Double(p.milestonesDone) / Double(max(1, p.milestonesTotal))
                : p.actual / max(0.0001, g.target)
            return InsightsSnapshot.GoalLine(title: g.title, detail: GoalFormat.progress(g, p), fraction: fraction, onPace: p.onPace)
        }

        return InsightsSnapshot(
            generatedAt: now, todaySeconds: sum.focusSeconds, averageSeconds: average,
            blocks: sum.sessionsTotal, deepBlocks: sum.deepBlocks, focusQuality: sum.focusQuality,
            interruptions: sum.selfInterruptions + sum.externalInterruptions, streak: streak,
            week: Array(week), tags: Array(slices), goals: Array(goals),
            insight: insight(activity: activity, stats: stats, today: today, model: model, now: now),
            live: live(model, now: now))
    }

    /// One line: a proven pattern, else the best hour so far, else the best day this week.
    private static func insight(activity: Activity, stats: [DayStat], today: Date, model: AppModel, now: Date) -> String? {
        let clock = model.clock
        if let rule = Insights.rules(activity: activity, settings: model.settings, clock: clock, tags: model.tags,
                                     estimate: nil, now: now).first {
            return rule.title
        }
        let hours = Insights.byHour(sessions: activity.sessions, calendar: clock.calendar).filter { $0.n >= 3 && $0.medianFocus != nil }
        if hours.count >= 2, let best = hours.max(by: { ($0.medianFocus ?? 0) < ($1.medianFocus ?? 0) }) {
            return "You focus best around \(Insights.hourLabel(best.hour))"
        }
        if let best = stats.suffix(7).filter({ $0.day != today }).max(by: { $0.focusSeconds < $1.focusSeconds }), best.focusSeconds > 0 {
            return "Best day this week: \(best.day.formatted(.dateTime.weekday(.wide))) · \(Fmt.duration(best.focusSeconds))"
        }
        return nil
    }

    private static func live(_ model: AppModel, now: Date) -> InsightsSnapshot.Live? {
        let engine = model.engine
        guard let a = engine.active, let session = engine.session else { return nil }
        let tag = model.tags.tag(session.primaryTagID)
        var live = InsightsSnapshot.Live(label: tag?.name ?? "Focus", colorHex: tag?.colorHex ?? "#00F2FE",
                                         intention: session.intention, isBreak: a.isOnBreak, isPaused: a.isPaused)
        if a.isReflecting {
            live.frozenText = "Done"
        } else if a.isOnBreak {
            if let r = engine.breakRemaining(now: now), r > 0 { live.endsAt = now.addingTimeInterval(r) } else { live.frozenText = "Over" }
        } else if a.isPaused {
            live.frozenText = "Paused"
        } else if let r = engine.workRemaining(now: now) {
            if r > 0 { live.endsAt = now.addingTimeInterval(r) } else { live.countsUpFrom = now.addingTimeInterval(r) }
        } else {
            live.countsUpFrom = now.addingTimeInterval(-engine.workSeconds(now: now))
        }
        return live
    }
}
