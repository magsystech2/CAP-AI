import Foundation
import Testing
@testable import KeelCore

/// Words half a second long. "|" is a pause.
private func said(_ text: String) -> [Word] {
    var at = 0.0
    var out: [Word] = []
    for (id, word) in text.split(separator: " ").enumerated() {
        out.append(Word(id: id, text: word == "|" ? "" : String(word), start: at, end: at + 0.5, auto: word == "|" ? .pause : nil, kind: word == "|" ? .pause : .word))
        at += 0.5
    }
    return out
}
private func marked(_ text: String) -> String { WordTimes.markAsides(said(text)).filter { $0.auto == .filler }.map(\.text).joined(separator: " ") }

@Test func likeAndYouKnowAreFillersOnlyOnTheirOwn() {
    #expect(marked("It was, like, really good.") == "like,")
    #expect(marked("So I went, you know, straight home.") == "you know,")
    #expect(marked("It was | like | huge.") == "like")
    #expect(marked("You know, it works.") == "You know,")
    #expect(marked("It takes time, you know.") == "you know.")
    for fine in ["I like it.", "Do you know?", "It looks like rain.", "Things I like, and more.", "You know the way.", "Like this one.", "He said, you know the way.", "Foods like, say, bread.", "I left. You know | the rest."] { #expect(marked(fine) == "", "\(fine)") }
}

private func twice() -> Project {
    let words = WordTimes.markRetakes(said("We open at nine, sharp. | We open at nine sharp. | Come by."))
    return Project(title: "Test", clip: Clip(file: "a.mov", info: SourceInfo(duration: 6.5, width: 1080, height: 1920, fps: 30)), take: Take(words: words, duration: 6.5), hasTranscript: true, hearsFillers: true)
}

@Test func theEarlierTakeCanStandInForTheLater() throws {
    var project = twice()
    project.review = SeenCuts()
    let item = try #require(project.reviewItems(project.unreviewed).first { $0.why == .retake })
    let later = try #require(project.laterTake(of: item))
    #expect(project.take.words.filter { later.contains($0.id) }.map(\.text).joined(separator: " ") == "We open at nine sharp.")
    #expect(project.take.line(project.edits) == "We open at nine sharp. Come by.")
    let before = project
    var worked = project.swapTakes(item); #expect(worked); project.noteCuts(since: before, by: .person)
    #expect(project.take.line(project.edits) == "We open at nine, sharp. Come by." && project.usesEarlier(item))
    worked = project.swapTakes(item); #expect(worked)
    #expect(project.take.line(project.edits) == "We open at nine sharp. Come by." && project.edits.keep == before.edits.keep)
    project.edits.locked = [later[0]]
    worked = project.swapTakes(item); #expect(!worked)
}

@Test func trimmingStopsAtTheEndOfAScene() throws {
    var project = twice()
    let scene = try #require(project.scenes.last)
    for _ in 0..<60 { project.trim(scene.id, start: 0.1) }
    let stuck = try #require(project.scenes.last?.trimStart), length = project.plan.length
    #expect(stuck < 2)
    project.trim(scene.id, start: -0.1)
    #expect(project.plan.length > length)
}
