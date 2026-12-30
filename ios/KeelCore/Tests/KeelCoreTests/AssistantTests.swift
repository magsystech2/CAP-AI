import Foundation
import Testing
@testable import KeelCore

/// Everything around the model. What the model itself picks can't be promised, so it is shown before it is applied.
private func video(_ lines: [String]) -> Project {
    var words: [Word] = [], at = 0.0
    for line in lines {
        for text in line.split(separator: " ") { words.append(Word(id: words.count, text: String(text), start: at, end: at + 0.3)); at += 0.3 }
        words.append(Word(id: words.count, text: "", start: at, end: at + 0.6, auto: .pause, kind: .pause)); at += 0.6
    }
    return Project(title: "Test", clip: Clip(file: "a.mov", info: SourceInfo(duration: at, width: 1080, height: 1920, fps: 30)), take: Take(words: words, duration: at), hasTranscript: true, hearsFillers: true)
}
private let sample = video(["Hello and welcome.", "The price is basically high.", "My dog basically ate it.", "Bye for now."])
private func step(_ act: Assistant.Act, _ about: String = "", _ seconds: Int = 0) -> Assistant.Step { Assistant.Step(act: act, about: about, seconds: seconds) }

@Test func readsLengths() {
    #expect(Assistant.seconds(in: "make it 30 seconds") == 30)
    #expect(Assistant.seconds(in: "under a minute") == 60)
    #expect(Assistant.seconds(in: "a minute and a half please") == 90)
    #expect(Assistant.seconds(in: "about 1:15 long") == 75)
    #expect(Assistant.seconds(in: "cut the first 5 seconds") == nil)
    #expect(Assistant.seconds(in: "remove the dog") == nil)
}

@Test func splitsOnlySeparateRequests() {
    #expect(Assistant.parts(of: "cut the cat and make it square") == ["cut the cat", "make it square"])
    #expect(Assistant.parts(of: "start with the sunset, cut the water and make it vertical").count == 3)
    #expect(Assistant.parts(of: "cut the cat and the dog") == ["cut the cat and the dog"])
    #expect(Assistant.parts(of: "remove the part about bread") == ["remove the part about bread"])
}

@Test func correctsCommonMisreadings() {
    let kept = Assistant.settle([step(.setLength, "video", 30), step(.keepOnly, "dog joke")], for: "make it 30 seconds and keep the dog joke")
    #expect(kept.map(\.act) == [.setLength, .protect])
    #expect(Assistant.settle([step(.keepOnly, "dog")], for: "only keep the dog").map(\.act) == [.keepOnly])
    #expect(Assistant.settle([step(.cut, "basically")], for: "take out every basically").map(\.act) == [.cutWord])
    #expect(Assistant.settle([step(.cut, "extra content")], for: "trim it to under a minute").map(\.seconds) == [60])
    #expect(Assistant.settle([step(.cut, "thanks")], for: "move the thanks to the start").map(\.act) == [.moveToStart])
    #expect(StudioAction.settle([.loose], for: "shorten the pauses") == [.tight])
    #expect(StudioAction.settle([.loose], for: "keep longer pauses") == [.loose])
}

@Test func countsPlaces() {
    #expect(Assistant.place("the last two sentences", count: 5) == [3, 4])
    #expect(Assistant.place("first sentence", count: 5) == [0])
    #expect(Assistant.place("the last sentence about dogs", count: 5) == nil)
}

@Test func findsWordsAndTopics() {
    #expect(Assistant.said("Basically", in: sample).count == 2)
    #expect(Assistant.said("ate it", in: sample).count == 1)
    #expect(Assistant.said("zebra", in: sample).isEmpty)
    let lines = Assistant.lines(sample)
    #expect(lines.count == 4)
    #expect(Assistant.naming("the dog bit", in: lines) == [2])
    #expect(Assistant.naming("the weather forecast", in: lines).isEmpty)
}

@Test func appliesOnlyWhatIsChosen() throws {
    let lines = Assistant.lines(sample)
    let cut = Assistant.Change(kind: .cut, title: "", lines: [lines[1]])
    let after = try #require(Assistant.apply([cut], to: sample))
    #expect(Assistant.lines(after).map(\.text) == [lines[0], lines[2], lines[3]].map(\.text))
    #expect(Assistant.cutLines(after).map(\.text) == [lines[1].text])
    let back = try #require(Assistant.apply([.init(kind: .back, title: "", lines: Assistant.cutLines(after))], to: after))
    #expect(Assistant.lines(back).map(\.text) == lines.map(\.text))
    // Cutting everything is refused, and a lock wins.
    #expect(Assistant.apply([.init(kind: .cut, title: "", lines: lines)], to: sample) == nil)
    var locked = sample
    locked.edits.locked = Set(lines[1].ids)
    #expect(Assistant.apply([cut], to: locked)?.plan == locked.plan)
}

@Test func movesASentenceWithItsPause() throws {
    let lines = Assistant.lines(sample)
    let first = try #require(Assistant.apply([.init(kind: .first, title: "", lines: [lines[2]])], to: sample))
    #expect(Assistant.lines(first).map(\.text) == [2, 0, 1, 3].map { lines[$0].text })
    #expect(!first.scenes.contains { scene in first.take.words(in: scene).allSatisfy { $0.kind == .pause } })
    #expect(abs(first.plan.length - sample.plan.length) < 0.2)
    let last = try #require(Assistant.apply([.init(kind: .last, title: "", lines: [lines[0]])], to: sample))
    #expect(Assistant.lines(last).map(\.text) == [1, 2, 3, 0].map { lines[$0].text })
}
