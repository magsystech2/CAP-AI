import AVFoundation
import KeelCore
import Observation

/// The tunes that come with LineCut. They were written for it, so there is no license to keep to.
/// Each starts at once and ends where it began, so it can go round under a longer video.
enum Tune: String, CaseIterable, Identifiable, Sendable {
    case sunnySide = "sunny-side", goldenHour = "golden-hour", bigDay = "big-day", slowMorning = "slow-morning"
    case weekend, littleSteps = "little-steps", nightDrive = "night-drive", farAway = "far-away"

    var id: Self { self }

    var name: String {
        switch self {
        case .sunnySide: "Sunny side"
        case .goldenHour: "Golden hour"
        case .bigDay: "Big day"
        case .slowMorning: "Slow morning"
        case .weekend: "Weekend"
        case .littleSteps: "Little steps"
        case .nightDrive: "Night drive"
        case .farAway: "Far away"
        }
    }

    /// What it sounds like, for people who can't try them all.
    var mood: String {
        switch self {
        case .sunnySide: "Cheerful, with ukulele"
        case .goldenHour: "Mellow, with electric piano"
        case .bigDay: "Upbeat, with claps"
        case .slowMorning: "Calm piano"
        case .weekend: "A dance beat"
        case .littleSteps: "Playful, with kalimba"
        case .nightDrive: "Eighties synths"
        case .farAway: "Slow strings"
        }
    }

    var symbol: String {
        switch self {
        case .sunnySide: "sun.max"
        case .goldenHour: "sun.horizon"
        case .bigDay: "party.popper"
        case .slowMorning: "cup.and.saucer"
        case .weekend: "figure.dance"
        case .littleSteps: "pawprint"
        case .nightDrive: "car"
        case .farAway: "mountain.2"
        }
    }

    /// Puts it under the whole video, in place of the tune that was there.
    func add(to project: inout Project, in folder: URL, volume: Double) throws {
        let file = Sound.tunePrefix + rawValue + ".m4a", place = folder.appending(path: file)
        if !FileManager.default.fileExists(atPath: place.path) {
            guard let url = Bundle.main.url(forResource: rawValue, withExtension: "m4a") else { throw MediaError.unreadable }
            try FileManager.default.copyItem(at: url, to: place)
        }
        project.setTune(Sound(kind: .music, title: name, file: file, volume: volume))
    }
}

/// Plays a tune while someone chooses one.
@MainActor @Observable
final class TunePlayer {
    private(set) var playing: Tune?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var end: Task<Void, Never>?

    func play(_ tune: Tune) {
        stop()
        guard let url = Bundle.main.url(forResource: tune.rawValue, withExtension: "m4a"), let player = try? AVAudioPlayer(contentsOf: url), player.play() else { return }
        self.player = player
        playing = tune
        end = Task { [weak self] in
            try? await Task.sleep(for: .seconds(player.duration))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        end?.cancel()
        player?.stop()
        player = nil
        playing = nil
    }
}
