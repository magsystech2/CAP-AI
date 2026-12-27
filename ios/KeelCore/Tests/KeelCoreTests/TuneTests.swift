import Testing
@testable import KeelCore

@Suite struct TuneTests {
    private func project() -> Project {
        Project(title: "Test", clip: Clip(file: "a.mov", info: SourceInfo(duration: 4, width: 1080, height: 1920, fps: 30)), take: Take(words: [], duration: 4), hasTranscript: true, hearsFillers: true)
    }

    @Test func aNewTuneTakesThePlaceAndVolumeOfTheLast() {
        var p = project()
        p.sounds = [Sound(kind: .effect, title: "Pop", file: "effect-pop.wav", volume: 0.6), Sound(kind: .music, title: "Mine", file: "mine.mp3", volume: 0.2)]
        p.setTune(Sound(kind: .music, title: "Weekend", file: "tune-weekend.m4a", volume: 0.15))
        #expect(p.sounds.map(\.title) == ["Pop", "Mine", "Weekend"])
        p.sounds[2].volume = 0.4
        p.setTune(Sound(kind: .music, title: "Far away", file: "tune-far-away.m4a", volume: 0.15))
        #expect(p.sounds.map(\.title) == ["Pop", "Mine", "Far away"])
        #expect(p.sounds[2].volume == 0.4)
        p.setTune(nil)
        #expect(p.sounds.map(\.title) == ["Pop", "Mine"])
    }

    @Test func onlyMusicFilesOfTheAppCount() {
        #expect(Sound(kind: .music, title: "a", file: "tune-weekend.m4a", volume: 1).isTune)
        #expect(!Sound(kind: .music, title: "a", file: "my tune-weekend.m4a", volume: 1).isTune)
        #expect(!Sound(kind: .effect, title: "a", file: "tune-weekend.m4a", volume: 1).isTune)
    }
}
