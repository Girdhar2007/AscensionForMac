import Foundation

/// What plays during a block or a break, saved as a short string in settings.
public enum SoundChoice: Hashable, Sendable {
    case none
    /// A generated soundscape, by name ("Rain", "Brown noise"…).
    case soundscape(String)
    /// One recording, by path relative to the recordings folder.
    case recording(String)
    /// A folder of recordings: the track that best fits the block's length is picked at start.
    case folder(String)

    public init(_ raw: String?) {
        guard let raw, let colon = raw.firstIndex(of: ":") else { self = .none; return }
        let value = String(raw[raw.index(after: colon)...])
        switch raw[..<colon] {
        case "soundscape": self = .soundscape(value)
        case "recording": self = .recording(value)
        case "folder": self = .folder(value)
        default: self = .none
        }
    }

    public var raw: String? {
        switch self {
        case .none: nil
        case .soundscape(let v): "soundscape:\(v)"
        case .recording(let v): "recording:\(v)"
        case .folder(let v): "folder:\(v)"
        }
    }
}

public struct RecordingTrack: Identifiable, Hashable, Sendable {
    public var id: String { relativePath }
    /// Path inside the recordings folder, e.g. "Deep_Focus/Deep Focus (30 Minutes) - The Best Binaural Beats.mp3".
    public var relativePath: String
    /// The subfolder it sits in ("" at the top level).
    public var folder: String
    public var title: String
    public var artist: String?
    public var duration: TimeInterval

    public init(relativePath: String, duration: TimeInterval) {
        self.relativePath = relativePath
        self.duration = duration
        let parts = relativePath.split(separator: "/").map(String.init)
        folder = parts.count > 1 ? parts.dropLast().joined(separator: "/") : ""
        let name = (parts.last ?? relativePath as String).replacingOccurrences(of: "." + ((parts.last ?? "") as NSString).pathExtension, with: "")
        // "Title - Artist" is the usual naming; keep the title short.
        if let dash = name.range(of: " - ", options: .backwards) {
            title = String(name[..<dash.lowerBound])
            artist = String(name[dash.upperBound...])
        } else {
            title = name
            artist = nil
        }
    }

    /// "Study Beats Only (No Vocal Prompts)" from "Study_Beats_Only_(No_Vocal_Prompts)".
    public static func displayName(forFolder folder: String) -> String {
        folder.isEmpty ? "Recordings" : folder.replacingOccurrences(of: "_", with: " ")
    }

    public var minutes: Int { Int((duration / 60).rounded()) }
}

public enum SoundMatching {
    /// The track in `tracks` that best fits a block: the shortest one that lasts the whole block,
    /// else the longest (it will loop). Flowtime (nil) takes the longest.
    public static func bestTrack(_ tracks: [RecordingTrack], forBlockMinutes minutes: Int?) -> RecordingTrack? {
        let usable = tracks.filter { $0.duration >= 60 }
        guard let minutes else { return usable.max { $0.duration < $1.duration } ?? tracks.first }
        let need = Double(minutes * 60) - 30
        if let fits = usable.filter({ $0.duration >= need }).min(by: { $0.duration < $1.duration }) { return fits }
        return usable.max { $0.duration < $1.duration } ?? tracks.first
    }

    /// The track a choice resolves to for a block of `minutes` (nil = Flowtime).
    public static func resolve(_ choice: SoundChoice, tracks: [RecordingTrack], blockMinutes: Int?) -> RecordingTrack? {
        switch choice {
        case .recording(let path): tracks.first { $0.relativePath == path }
        case .folder(let folder): bestTrack(tracks.filter { $0.folder == folder }, forBlockMinutes: blockMinutes)
        default: nil
        }
    }
}
