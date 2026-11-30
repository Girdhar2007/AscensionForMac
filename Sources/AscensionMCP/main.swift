import AscensionCore
import Foundation

// A minimal Model Context Protocol server: newline-delimited JSON-RPC 2.0 on stdin/stdout.
// It opens Ascension's database read-only for every call, so answers are always current.

let databasePath = ProcessInfo.processInfo.environment["ASCENSION_DB"]
    ?? Store.defaultDirectory.appendingPathComponent("ascension.sqlite").path
let supportedVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

func send(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

func encode<T: Encodable>(_ value: T) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
}

func schema(_ properties: [String: [String: Any]], required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": properties, "required": required]
}

let dateArg: [String: Any] = ["type": "string", "description": "A day as YYYY-MM-DD, or 'today' / 'yesterday'. Days start at the user's day-start hour (4am by default)."]
let tagArg: [String: Any] = ["type": "string", "description": "Optional tag name or path (e.g. 'Study' or 'Study › Reading'); includes child tags."]

let tools: [[String: Any]] = [
    ["name": "get_day",
     "description": "One day in Ascension: focus minutes, sessions (tag, intention, outcome, focus/energy ratings, reflection), deep blocks, interruptions, untracked time, notes, tasks and (if the user allows it) the journal entry.",
     "inputSchema": schema(["date": dateArg])],
    ["name": "get_range",
     "description": "Metrics over a date range: focus hours, time by tag, daily focus and deep blocks, completion rate, focus quality, interruptions per focused hour, break balance, transition drift, plan adherence, peak hours and rule-based patterns (each with its sample size).",
     "inputSchema": schema(["from": dateArg, "to": dateArg, "tag": tagArg], required: ["from", "to"])],
    ["name": "list_sessions",
     "description": "Every focus session in a date range with full detail.",
     "inputSchema": schema(["from": dateArg, "to": dateArg, "tag": tagArg], required: ["from", "to"])],
    ["name": "list_goals",
     "description": "Goals with pace: target, actual so far this period, expected by now, on/off pace, hours per day still needed (runway), projected finish, if-then plan and recent periods.",
     "inputSchema": schema(["include_inactive": ["type": "boolean", "description": "Include done and dropped goals."]])],
    ["name": "get_heatmap",
     "description": "Weekday × hour heatmap (24 values per weekday, hour 0 = midnight) of average focus minutes per week, focus quality or completion rate.",
     "inputSchema": schema(["weeks": ["type": "integer", "description": "How many weeks back (default 8)."],
                            "metric": ["type": "string", "enum": ["focus_minutes", "focus_quality", "completion_rate"]]])],
    ["name": "get_weekly_report",
     "description": "The weekly report for the week containing a date: hours by tag, deep blocks, completion, best and worst day, top interruptions and goal pace, each against the 4-week average.",
     "inputSchema": schema(["date": dateArg])],
    ["name": "search",
     "description": "Full-text search over notes, session intentions and reflections (and the journal, if the user allows it).",
     "inputSchema": schema(["query": ["type": "string"]], required: ["query"])],
    ["name": "get_journal",
     "description": "Journal entries in a date range. Only available if the user has switched on journal sharing in Ascension.",
     "inputSchema": schema(["from": dateArg, "to": dateArg], required: ["from", "to"])],
    ["name": "list_tags",
     "description": "All tags with their hierarchy paths.",
     "inputSchema": schema([:])],
]

enum ToolError: Error { case message(String) }

func call(_ name: String, _ args: [String: Any]) throws -> String {
    let store: Store
    do { store = try Store(path: databasePath, readOnly: true) } catch {
        throw ToolError.message("Couldn't open Ascension's database at \(databasePath): \(error)")
    }
    let r = Reports(store: store)
    func day(_ key: String) throws -> Date {
        guard let d = r.day(args[key] as? String) else { throw ToolError.message("'\(key)' must be YYYY-MM-DD, 'today' or 'yesterday'.") }
        return d
    }
    switch name {
    case "get_day": return encode(r.day(try day("date")))
    case "get_range": return encode(r.range(from: try day("from"), to: try day("to"), tag: args["tag"] as? String))
    case "list_sessions": return encode(r.sessions(from: try day("from"), to: try day("to"), tag: args["tag"] as? String))
    case "list_goals": return encode(r.goals(includeInactive: args["include_inactive"] as? Bool ?? false))
    case "get_heatmap":
        let metric: HeatMetric = switch args["metric"] as? String {
        case "focus_quality": .focusQuality
        case "completion_rate": .completionRate
        default: .focusMinutes
        }
        return encode(r.heatmap(weeks: max(1, min(52, args["weeks"] as? Int ?? 8)), metric: metric))
    case "get_weekly_report": return encode(r.weeklyReport(containing: try day("date")))
    case "search":
        guard let q = args["query"] as? String else { throw ToolError.message("'query' is required.") }
        return encode(r.search(q).map { ["kind": $0.kind, "day": $0.dayKey, "snippet": $0.snippet] })
    case "get_journal":
        guard let entries = r.journal(from: try day("from"), to: try day("to")) else {
            throw ToolError.message("Journal sharing is off. The user can switch it on in Ascension › Settings › Your data.")
        }
        return encode(entries)
    case "list_tags": return encode(r.tags())
    default: throw ToolError.message("Unknown tool \(name).")
    }
}

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let data = line.data(using: .utf8),
          let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        continue
    }
    let id = message["id"]
    let method = message["method"] as? String ?? ""
    let params = message["params"] as? [String: Any] ?? [:]
    guard let id else { continue } // Notifications (e.g. notifications/initialized) need no reply.

    switch method {
    case "initialize":
        let requested = params["protocolVersion"] as? String ?? supportedVersions[0]
        send(["jsonrpc": "2.0", "id": id, "result": [
            "protocolVersion": supportedVersions.contains(requested) ? requested : supportedVersions[0],
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "ascension", "version": "0.2.0"],
            "instructions": "Read-only access to the user's Ascension focus data: sessions, metrics, goals, notes and, only if they allow it, their journal. All numbers are computed from raw session events. Patterns are correlations, not causes; quote sample sizes.",
        ]])
    case "ping":
        send(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])
    case "tools/list":
        send(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        do {
            let text = try call(name, args)
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": text]], "isError": false]])
        } catch ToolError.message(let m) {
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": m]], "isError": true]])
        } catch {
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": "\(error)"]], "isError": true]])
        }
    default:
        send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
    }
}
