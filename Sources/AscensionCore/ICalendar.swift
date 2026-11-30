import Foundation

/// A timed event from an iCalendar (.ics) feed, such as Google Calendar's "secret address in iCal format".
public struct ICalEvent: Hashable, Sendable {
    public var uid: String
    public var title: String
    public var start: Date
    public var end: Date
}

/// A small iCalendar reader: VEVENTs with DTSTART/DTEND/DURATION (UTC, TZID or floating times),
/// line folding, escaped text, and repeating events (DAILY/WEEKLY/MONTHLY with INTERVAL, BYDAY, COUNT, UNTIL, EXDATE).
/// All-day events are skipped: they aren't blocks of time.
public enum ICalendar {
    struct RawEvent {
        var props: [(name: String, params: [String: String], value: String)] = []
        func first(_ name: String) -> (params: [String: String], value: String)? {
            props.first { $0.name == name }.map { ($0.params, $0.value) }
        }
        func all(_ name: String) -> [(params: [String: String], value: String)] {
            props.filter { $0.name == name }.map { ($0.params, $0.value) }
        }
    }

    /// Events overlapping `range`, with repeats expanded.
    public static func events(in text: String, range: DateInterval, defaultTimeZone: TimeZone = .current) -> [ICalEvent] {
        var result: [ICalEvent] = []
        var overrides: [String: Set<Date>] = [:]  // RECURRENCE-ID instances replace generated ones
        let raws = parse(text)
        for raw in raws {
            if let rid = raw.first("RECURRENCE-ID"), let uid = raw.first("UID")?.value,
               let d = date(rid.value, params: rid.params, tz: defaultTimeZone) {
                overrides[uid, default: []].insert(d)
            }
        }
        for raw in raws {
            guard let s = raw.first("DTSTART"), s.params["VALUE"] != "DATE", s.value.count > 8,
                  let start = date(s.value, params: s.params, tz: defaultTimeZone) else { continue }
            if raw.first("STATUS")?.value.uppercased() == "CANCELLED" { continue }
            var length: TimeInterval = 3600
            if let e = raw.first("DTEND"), let end = date(e.value, params: e.params, tz: defaultTimeZone) {
                length = end.timeIntervalSince(start)
            } else if let d = raw.first("DURATION"), let parsed = duration(d.value) {
                length = parsed
            }
            guard length > 0 else { continue }
            let uid = raw.first("UID")?.value ?? UUID().uuidString
            let title = unescape(raw.first("SUMMARY")?.value ?? "")
            let tz = s.params["TZID"].flatMap(TimeZone.init(identifier:)) ?? defaultTimeZone
            var starts = [start]
            if let rule = raw.first("RRULE")?.value, raw.first("RECURRENCE-ID") == nil {
                let excluded = Set(raw.all("EXDATE").flatMap { ex in
                    ex.value.split(separator: ",").compactMap { date(String($0), params: ex.params, tz: defaultTimeZone) }
                }).union(overrides[uid] ?? [])
                starts = expand(rule: rule, start: start, until: range.end, timeZone: tz).filter { !excluded.contains($0) }
            }
            for st in starts {
                let iv = DateInterval(start: st, duration: length)
                guard iv.end > range.start, iv.start < range.end else { continue }
                result.append(ICalEvent(uid: uid + "@" + String(Int(st.timeIntervalSince1970)), title: title, start: st, end: iv.end))
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    static func parse(_ text: String) -> [RawEvent] {
        // Unfold: a line starting with a space or tab continues the previous one.
        var lines: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = line.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += line.dropFirst()
            } else {
                lines.append(String(line))
            }
        }
        var events: [RawEvent] = []
        var current: RawEvent?
        var depth = 0  // skip VALARMs nested inside events
        for line in lines {
            if line == "BEGIN:VEVENT" { current = RawEvent(); depth = 0; continue }
            if line == "END:VEVENT" { if let c = current { events.append(c) }; current = nil; continue }
            guard current != nil else { continue }
            if line.hasPrefix("BEGIN:") { depth += 1; continue }
            if line.hasPrefix("END:") { depth -= 1; continue }
            guard depth == 0, let colon = line.firstIndex(of: ":") else { continue }
            let head = line[..<colon].split(separator: ";").map(String.init)
            var params: [String: String] = [:]
            for p in head.dropFirst() {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            current?.props.append((head.first?.uppercased() ?? "", params, String(line[line.index(after: colon)...])))
        }
        return events
    }

    static func date(_ value: String, params: [String: String], tz: TimeZone) -> Date? {
        var cal = Calendar(identifier: .gregorian)
        let v = value.trimmingCharacters(in: .whitespaces)
        if v.hasSuffix("Z") { cal.timeZone = TimeZone(identifier: "UTC")! }
        else { cal.timeZone = params["TZID"].flatMap(TimeZone.init(identifier:)) ?? tz }
        let digits = v.filter(\.isNumber)
        guard digits.count >= 8 else { return nil }
        func n(_ from: Int, _ len: Int) -> Int? {
            let s = digits.index(digits.startIndex, offsetBy: from)
            guard let e = digits.index(s, offsetBy: len, limitedBy: digits.endIndex) else { return nil }
            return Int(digits[s..<e])
        }
        var c = DateComponents(year: n(0, 4), month: n(4, 2), day: n(6, 2))
        if digits.count >= 14 { c.hour = n(8, 2); c.minute = n(10, 2); c.second = n(12, 2) }
        return cal.date(from: c)
    }

    /// "PT1H30M", "P1D" → seconds.
    static func duration(_ value: String) -> TimeInterval? {
        var total = 0.0, number = ""
        var inTime = false
        for ch in value.uppercased() {
            switch ch {
            case "P", "+": continue
            case "T": inTime = true
            case "0"..."9": number.append(ch)
            default:
                let n = Double(number) ?? 0
                number = ""
                switch ch {
                case "W": total += n * 7 * 86400
                case "D": total += n * 86400
                case "H": total += n * 3600
                case "M": total += inTime ? n * 60 : n * 30 * 86400
                case "S": total += n
                default: return nil
                }
            }
        }
        return total > 0 ? total : nil
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "\\N", with: " ")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// Occurrence starts up to `until` (and at most 2,000).
    static func expand(rule: String, start: Date, until limit: Date, timeZone: TimeZone) -> [Date] {
        var parts: [String: String] = [:]
        for p in rule.split(separator: ";") {
            let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { parts[kv[0].uppercased()] = kv[1] }
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.firstWeekday = 2
        let interval = max(1, Int(parts["INTERVAL"] ?? "1") ?? 1)
        let count = parts["COUNT"].flatMap(Int.init)
        let until = parts["UNTIL"].flatMap { date($0, params: [:], tz: timeZone) }
        let end = min(limit, until ?? limit)
        let dayCodes = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
        let byDay = (parts["BYDAY"] ?? "").split(separator: ",").compactMap { code -> Int? in
            dayCodes[String(code.suffix(2))]
        }
        let time = cal.dateComponents([.hour, .minute, .second], from: start)
        var out: [Date] = []
        func add(_ d: Date) -> Bool {
            guard d >= start else { return true }
            if let count, out.count >= count { return false }
            guard d <= end else { return false }
            out.append(d)
            return out.count < 2000
        }
        switch parts["FREQ"]?.uppercased() {
        case "DAILY":
            var d = start
            while add(d) { d = cal.date(byAdding: .day, value: interval, to: d)! }
        case "WEEKLY":
            let days = byDay.isEmpty ? [cal.component(.weekday, from: start)] : byDay
            var weekStart = cal.dateInterval(of: .weekOfYear, for: start)!.start
            outer: while weekStart <= end {
                for wd in days.sorted(by: { ($0 + 5) % 7 < ($1 + 5) % 7 }) {
                    var c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: weekStart)
                    c.weekday = wd
                    c.hour = time.hour; c.minute = time.minute; c.second = time.second
                    guard let d = cal.date(from: c) else { continue }
                    if !add(d) { break outer }
                }
                weekStart = cal.date(byAdding: .weekOfYear, value: interval, to: weekStart)!
            }
        case "MONTHLY":
            var d = start
            while add(d) { d = cal.date(byAdding: .month, value: interval, to: d)! }
        case "YEARLY":
            var d = start
            while add(d) { d = cal.date(byAdding: .year, value: interval, to: d)! }
        default:
            out = [start]
        }
        return out
    }
}
