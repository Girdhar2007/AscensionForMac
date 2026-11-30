import AppKit
import AscensionCore
import AVFoundation
import Observation

/// The recordings folder: subfolders are categories, audio files are tracks.
@Observable
final class RecordingLibrary {
    private(set) var folder: URL?
    private(set) var tracks: [RecordingTrack] = []

    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac"]

    /// Checked in order when no folder is chosen; unprotected places first so macOS doesn't ask for Desktop access.
    static var defaultCandidates: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Ascension/ASCENSION_RECORDINGS", "Music/ASCENSION_RECORDINGS", "Documents/ASCENSION_RECORDINGS",
                "Desktop/ASCENSION_RECORDINGS"].map { home.appendingPathComponent($0, isDirectory: true) }
    }

    /// Folders in the order they appear, for menus.
    var folders: [String] {
        var seen: [String] = []
        for t in tracks where !seen.contains(t.folder) { seen.append(t.folder) }
        return seen
    }

    func tracks(in folder: String) -> [RecordingTrack] { tracks.filter { $0.folder == folder } }

    func url(for track: RecordingTrack) -> URL? { folder?.appendingPathComponent(track.relativePath) }

    func reload(chosen path: String?) {
        let fm = FileManager.default
        let candidates = path.map { [URL(fileURLWithPath: $0, isDirectory: true)] } ?? Self.defaultCandidates
        var isDir: ObjCBool = false
        guard let root = candidates.first(where: { fm.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue }) else {
            folder = nil
            tracks = []
            return
        }
        folder = root
        var found: [RecordingTrack] = []
        let rootPath = root.standardizedFileURL.path
        if let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in walker where Self.audioExtensions.contains(url.pathExtension.lowercased()) {
                let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
                let duration = (try? AVAudioPlayer(contentsOf: url))?.duration ?? 0
                found.append(RecordingTrack(relativePath: relative, duration: duration))
            }
        }
        // Folders alphabetically, tracks shortest first within each.
        tracks = found.sorted { ($0.folder, $0.duration, $0.title) < ($1.folder, $1.duration, $1.title) }
    }
}

/// Plays one thing at a time (a recording or a generated soundscape) and fades it out when asked.
@Observable
final class AudioDirector {
    enum Role { case focus, rest, manual }

    private(set) var title: String?
    private(set) var role: Role?
    private(set) var isPaused = false
    /// Total length for recordings; nil for endless soundscapes.
    private(set) var duration: TimeInterval?

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored let soundscape = Soundscape()
    @ObservationIgnored private var generation = 0

    var isPlaying: Bool { title != nil }
    var currentTime: TimeInterval { player?.currentTime ?? 0 }

    func play(track url: URL, title: String, loop: Bool, volume: Double, role: Role, startAt: TimeInterval = 0) {
        stop(fade: false)
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.numberOfLoops = loop ? -1 : 0
        p.volume = 0
        if startAt > 0, p.duration > 0 { p.currentTime = startAt.truncatingRemainder(dividingBy: p.duration) }
        p.prepareToPlay()
        p.play()
        p.setVolume(Float(volume), fadeDuration: 1.5)
        player = p
        self.title = title
        self.role = role
        duration = p.duration
        isPaused = false
    }

    func play(soundscape kind: Soundscape.Kind, volume: Double, role: Role) {
        stop(fade: false)
        soundscape.play(kind, volume: volume)
        title = kind.rawValue
        self.role = role
        duration = nil
        isPaused = false
    }

    func pause() {
        guard isPlaying, !isPaused else { return }
        player?.pause()
        if player == nil { soundscape.setVolume(0) }
        isPaused = true
    }

    func resume(volume: Double) {
        guard isPlaying, isPaused else { return }
        player?.play()
        if player == nil { soundscape.setVolume(volume) }
        isPaused = false
    }

    func setVolume(_ v: Double) {
        player?.volume = Float(v)
        if player == nil, isPlaying, !isPaused { soundscape.setVolume(v) }
    }

    /// Stops playback, optionally fading out over a couple of seconds first.
    func stop(fade: Bool) {
        generation += 1
        let p = player
        player = nil
        title = nil
        role = nil
        duration = nil
        isPaused = false
        if fade, let p, p.isPlaying {
            p.setVolume(0, fadeDuration: 2.5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { p.stop() }
        } else {
            p?.stop()
        }
        soundscape.stop()
    }
}
