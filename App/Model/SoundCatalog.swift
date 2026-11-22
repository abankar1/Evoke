import AVFoundation
import Foundation
import Observation
import ReminderCore

struct Sound: Decodable, Hashable, Identifiable {
    enum Group: String, Decodable, CaseIterable, Identifiable {
        case practical, fun, whacky

        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    let id: String
    let name: String
    let group: Group
    let file: String
    let duration: Double
    /// A version of about 28 s for alarms, whose sounds play once. Not every sound has one.
    let alarmFile: String?
}

/// The bundled sound library, read from `sounds.json`.
struct SoundCatalog {
    private struct File: Decodable {
        let sounds: [Sound]
    }

    static let shared = SoundCatalog(bundle: .main)

    /// What `SoundID.appDefault` plays.
    private static let appDefaultSound = "bell-classic"

    let sounds: [Sound]
    private let byID: [String: Sound]

    init(bundle: Bundle) {
        let url = bundle.url(forResource: "sounds", withExtension: "json")
        let file = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(File.self, from: $0) }
        sounds = file?.sounds ?? []
        byID = Dictionary(sounds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// What to play, or nil for the system's own sound. A sound that has left the catalog plays the app's default.
    func sound(id: String) -> Sound? {
        id == SoundID.system ? nil : byID[id] ?? byID[Self.appDefaultSound]
    }

    func name(id: String) -> String {
        id == SoundID.system ? "iOS Default" : byID[id]?.name ?? "Nudge Default"
    }
}

/// Plays a sound once while choosing one.
@MainActor @Observable
final class SoundPreview {
    private(set) var playingID: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    /// Stops this play when the sound ends. Cancelled with it, so it can't cut short a later play of the same sound.
    @ObservationIgnored private var autoStop: Task<Void, Never>?

    func toggle(_ sound: Sound) {
        if playingID == sound.id {
            stop()
        } else {
            play(sound)
        }
    }

    func stop() {
        halt()
        // Brings back any music it turned down.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func halt() {
        autoStop?.cancel()
        autoStop = nil
        player?.stop()
        player = nil
        playingID = nil
    }

    private func play(_ sound: Sound) {
        // The session stays on between sounds, so other audio isn't turned up and down again in between.
        halt()
        guard let url = Bundle.main.url(forResource: sound.file, withExtension: nil) else { return }
        // Audible in Silent mode, which is the point when choosing a sound.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
        playingID = sound.id
        autoStop = Task { [weak self, duration = sound.duration] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }
}
