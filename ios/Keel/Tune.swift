import AVFoundation
import KeelCore
import Observation

/// The tunes that come with LineCut. They were written for it, so there is no license to keep to.
/// Each starts at once and ends where it began, so it can go round under a longer video.
enum Tune: String, CaseIterable, Identifiable, Sendable {
    case sunnySide = "sunny-side", goldenHour = "golden-hour", bigDay = "big-day", slowMorning = "slow-morning"
    case weekend, littleSteps = "little-steps", nightDrive = "night-drive", farAway = "far-away"
    case streetBeat = "street-beat", bigEntry = "big-entry", villageFlute = "village-flute", firstRain = "first-rain"
    case openSky = "open-sky", moonlight

    /// The ones with a South Indian feel have a place of their own.
    static let southIndian: [Tune] = [.streetBeat, .bigEntry, .villageFlute, .firstRain, .openSky, .moonlight]
    static let everyday = allCases.filter { !southIndian.contains($0) }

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
        case .streetBeat: "Street beat"
        case .bigEntry: "Big entry"
        case .villageFlute: "Village flute"
        case .firstRain: "First rain"
        case .openSky: "Open sky"
        case .moonlight: "Moonlight"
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
        case .streetBeat: "Street drums and horns"
        case .bigEntry: "Heavy drums and low horns"
        case .villageFlute: "Flute, guitar and tabla"
        case .firstRain: "Violins and flute"
        case .openSky: "Voices and guitar"
        case .moonlight: "Harmonium and hand drums"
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
        case .streetBeat: "hifispeaker.2"
        case .bigEntry: "bolt"
        case .villageFlute: "leaf"
        case .firstRain: "cloud.rain"
        case .openSky: "bird"
        case .moonlight: "moon.stars"
        }
    }

    /// How it counts. Each file starts on the first beat of a bar and is a whole number of bars long.
    var beat: Beat {
        switch self {
        case .farAway: Beat(69, bar: 3)
        case .slowMorning: Beat(72)
        case .goldenHour: Beat(78)
        case .villageFlute: Beat(84)
        case .moonlight: Beat(88)
        case .bigEntry: Beat(90)
        case .nightDrive, .firstRain, .openSky: Beat(100)
        case .littleSteps: Beat(104)
        case .sunnySide: Beat(112)
        case .weekend: Beat(122)
        case .bigDay, .streetBeat: Beat(126)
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
