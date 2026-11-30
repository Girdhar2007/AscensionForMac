import Foundation

/// Maps instants to "days" that start at `dayStartHour` (4am by default), so
/// late-night work lands on the day it belongs to.
public struct DayClock: Sendable {
    public var dayStartHour: Int
    public var calendar: Calendar

    public init(dayStartHour: Int = 4, timeZone: TimeZone = .current) {
        self.dayStartHour = dayStartHour
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        self.calendar = cal
    }

    /// The calendar date (midnight) that `date` belongs to.
    public func dayDate(for date: Date) -> Date {
        let shifted = date.addingTimeInterval(-Double(dayStartHour) * 3600)
        return calendar.startOfDay(for: shifted)
    }

    /// "yyyy-MM-dd" key for the day `date` belongs to.
    public func dayKey(for date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: dayDate(for: date))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public func date(forKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// `dayDate` (midnight) + offset minutes, DST-safe.
    public func instant(on dayDate: Date, minutes: Int) -> Date {
        calendar.date(byAdding: .minute, value: minutes, to: dayDate) ?? dayDate.addingTimeInterval(Double(minutes) * 60)
    }

    /// The full logical day: dayStartHour → next day's dayStartHour.
    public func interval(forDay dayDate: Date) -> DateInterval {
        let start = instant(on: dayDate, minutes: dayStartHour * 60)
        let next = calendar.date(byAdding: .day, value: 1, to: dayDate)!
        return DateInterval(start: start, end: instant(on: next, minutes: dayStartHour * 60))
    }

    /// The working window, kept inside the logical day (e.g. 4am to 4am) and at least an hour long.
    public func workingWindow(forDay dayDate: Date, settings: AppSettings) -> DateInterval {
        let (s, e) = Self.normalisedWindow(start: settings.workingWindowStartMinutes, end: settings.workingWindowEndMinutes,
                                           dayStartHour: dayStartHour)
        return DateInterval(start: instant(on: dayDate, minutes: s), end: instant(on: dayDate, minutes: e))
    }

    /// Minutes after midnight, moved inside [day start, day start + 24h] with end after start.
    public static func normalisedWindow(start: Int, end: Int, dayStartHour: Int) -> (Int, Int) {
        let lo = dayStartHour * 60, hi = lo + 24 * 60
        var s = start, e = end
        if s < lo || s >= hi { s = lo }   // a start before the day begins snaps to the day start
        if e <= s { e += 24 * 60 }          // an end before the start runs past midnight
        e = min(e, hi)
        if e - s < 60 { s = max(lo, e - 60) }
        return (s, e)
    }

    public func addingDays(_ n: Int, to dayDate: Date) -> Date {
        calendar.date(byAdding: .day, value: n, to: dayDate)!
    }
}
