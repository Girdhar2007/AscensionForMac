import AscensionCore
import SwiftUI

/// Pick what plays: nothing, a generated soundscape, one recording, or a folder
/// (the track that best fits the block is chosen when it starts).
struct SoundPicker: View {
    let model: AppModel
    @Binding var choice: SoundChoice
    /// Block length used to preview which track a folder resolves to (nil = Flow).
    var blockMinutes: Int?
    var noneLabel = "No sound"

    var body: some View {
        Menu {
            SoundChoiceItems(model: model, choice: $choice, noneLabel: noneLabel)
        } label: {
            Label(description, systemImage: icon).lineLimit(1)
        }
        .fixedSize()
        .help("What plays during the block")
    }

    private var icon: String {
        switch choice {
        case .none: "speaker.slash"
        case .soundscape: "water.waves"
        case .recording, .folder: "music.note"
        }
    }

    private var description: String {
        let lib = model.recordings
        switch choice {
        case .none:
            return noneLabel
        case .soundscape(let name):
            return name
        case .recording(let path):
            return lib.tracks.first { $0.relativePath == path }?.title ?? "Missing recording"
        case .folder(let folder):
            let name = RecordingTrack.displayName(forFolder: folder)
            guard let t = SoundMatching.resolve(choice, tracks: lib.tracks, blockMinutes: blockMinutes) else { return name }
            return "\(name): \(t.minutes) min track"
        }
    }
}

/// What's playing, with pause and stop. Shown in the menu bar panel while anything plays.
struct NowPlayingRow: View {
    let model: AppModel

    var body: some View {
        let audio = model.audio
        if audio.isPlaying {
            HStack(spacing: 8) {
                Image(systemName: audio.duration == nil ? "water.waves" : "music.note")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(audio.title ?? "").lineLimit(1).font(.callout)
                    if let total = audio.duration {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text("\(Fmt.clock(audio.currentTime)) / \(Fmt.clock(total))"
                                 + (audio.role == .manual ? "" : audio.role == .rest ? " · break" : " · with this block"))
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    } else {
                        Text(audio.role == .manual ? "Soundscape" : "Soundscape · with this block")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(action: model.toggleAudioPause) {
                    Image(systemName: audio.isPaused ? "play.fill" : "pause.fill")
                }
                .help(audio.isPaused ? "Resume" : "Pause the sound")
                Button(action: model.stopAudio) { Image(systemName: "stop.fill") }
                    .help("Stop the sound")
            }
            .buttonStyle(.borderless)
        }
    }
}

/// The choices (none, soundscapes, each folder's best fit and tracks), with a tick on the current one.
struct SoundChoiceItems: View {
    let model: AppModel
    @Binding var choice: SoundChoice
    var noneLabel = "No sound"

    var body: some View {
        let lib = model.recordings
        item(.none, noneLabel)
        Section("Soundscapes") {
            ForEach(Soundscape.Kind.allCases) { k in item(.soundscape(k.rawValue), k.rawValue) }
        }
        ForEach(lib.folders, id: \.self) { folder in
            Section(RecordingTrack.displayName(forFolder: folder)) {
                item(.folder(folder), "Best fit for the block")
                ForEach(lib.tracks(in: folder)) { t in
                    item(.recording(t.relativePath), "\(t.title) · \(t.minutes) min")
                }
            }
        }
        if lib.tracks.isEmpty { Text("No recordings found") }
    }

    @ViewBuilder
    private func item(_ c: SoundChoice, _ text: String) -> some View {
        Button { choice = c } label: {
            if c == choice { Label(text, systemImage: "checkmark") } else { Text(text) }
        }
    }
}

/// The menu bar's one sound control: what plays with each block, play something now, stop.
struct FocusSoundsMenu: View {
    let model: AppModel

    var body: some View {
        let lib = model.recordings
        let minutes = model.store.value(Int.self, forKey: WheelKeys.minutes) ?? 25
        let current = model.defaultFocusSound
        Menu {
            Menu("With each block") {
                SoundChoiceItems(model: model, choice: Binding(
                    get: { model.defaultFocusSound },
                    set: { c in model.updateSettings { $0.focusSound = c.raw; $0.soundscape = nil } }))
            }
            Divider()
            Menu("Play a soundscape now") {
                ForEach(Soundscape.Kind.allCases) { k in
                    Button(k.rawValue) { model.playManually(.soundscape(k.rawValue)) }
                }
            }
            ForEach(lib.folders, id: \.self) { folder in
                Menu("Play \(RecordingTrack.displayName(forFolder: folder)) now") {
                    ForEach(lib.tracks(in: folder)) { t in
                        Button("\(t.title) · \(t.minutes) min") { model.playManually(.recording(t.relativePath)) }
                    }
                }
            }
            if model.audio.isPlaying {
                Divider()
                Button("Stop the sound", action: model.stopAudio)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: model.audio.isPlaying ? "speaker.wave.2.fill" : "speaker.wave.2")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Focus sounds").font(.body.weight(.semibold))
                    Text(summary(current, lib: lib, minutes: minutes)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .cardBackground(0.5, cornerRadius: 10)
        .help("Focus sounds")
    }

    private func summary(_ c: SoundChoice, lib: RecordingLibrary, minutes: Int) -> String {
        switch c {
        case .none: return "Off"
        case .soundscape(let name): return name
        case .recording(let path): return lib.tracks.first { $0.relativePath == path }?.title ?? "Missing recording"
        case .folder(let f):
            let t = SoundMatching.resolve(c, tracks: lib.tracks, blockMinutes: minutes)
            return RecordingTrack.displayName(forFolder: f) + (t.map { " · \($0.minutes) min" } ?? "")
        }
    }
}
