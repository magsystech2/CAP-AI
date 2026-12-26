import Foundation
import Testing
@testable import KeelCore

/// Um(0) We left ·3 by eight ·6 by eight ·9 Bye, with the first "by eight" a retake.
private func talk(reviewed: SeenCuts? = SeenCuts()) -> Project {
    let parts: [(String, Double, Reason?, Kind)] = [("Um", 0.3, .filler, .word), ("We", 0.3, nil, .word), ("left", 0.3, nil, .word), ("", 1.2, .pause, .pause),
        ("by", 0.3, .retake, .word), ("eight", 0.3, .retake, .word), ("", 0.2, .pause, .pause), ("by", 0.3, nil, .word), ("eight", 0.3, nil, .word), ("", 1.0, .pause, .pause), ("Bye", 0.3, nil, .word)]
    var words: [Word] = [], at = 0.0
    for (text, length, auto, kind) in parts { words.append(Word(id: words.count, text: text, start: at, end: at + length, auto: auto, kind: kind)); at += length }
    var project = Project(title: "Test", clip: Clip(file: "a.mov", info: SourceInfo(duration: at, width: 1080, height: 1920, fps: 30)), take: Take(words: words, duration: at), hasTranscript: true, hearsFillers: true)
    project.review = reviewed
    return project
}

private func edit(_ project: Project, by maker: Project.Maker, _ change: (inout Project) -> Void) -> Project {
    var next = project; change(&next); next.noteCuts(since: project, by: maker); return next
}

@Test func anAutomaticCutWaitsForAYes() {
    var project = talk()
    #expect(project.needsReview && project.unreviewed == [0, 3, 4, 5, 9])
    let items = project.reviewItems(project.unreviewed)
    #expect(items.map(\.why) == [.filler, .retake, .pause] && items.map(\.text) == ["Um", "by eight", ""])
    #expect(items[2].ids == [3, 9])
    project.confirmCuts()
    #expect(!project.needsReview)
}

@Test func puttingEverythingBackLeavesNothingToReview() {
    let project = edit(talk(), by: .rule) { for id in $0.unreviewed { $0.edits.keep[id] = true } }
    #expect(!project.needsReview)
}

@Test func cutsMadeByHandNeedNoReview() {
    var manual = talk(); manual.keepEverything()
    #expect(!manual.needsReview)
    let filler = edit(manual, by: .person) { $0.edits.toggle($0.take.words[0], kept: true) }
    #expect(filler.edits.keep[0] == nil && !filler.needsReview)
    let line = edit(manual, by: .rule) { $0.keep($0.scenes[0], false) }
    #expect(!line.needsReview)
}

@Test func onlyNewCutsComeUpAgain() {
    var project = talk(); project.edits.tightness = .loose; project.take.words[9].end = project.take.words[9].start + 0.6; project.confirmCuts()
    #expect(!project.needsReview)
    let tight = edit(project, by: .rule) { $0.edits.tightness = .tight }
    #expect(tight.unreviewed == [9])
}

@Test func olderProjectsStayAsTheyAreUntilSomethingNewGoes() throws {
    let old = talk(reviewed: nil)
    #expect(!old.needsReview)
    #expect(!edit(old, by: .rule) { $0.finish.speed = 1.5 }.needsReview)
    var loose = old; loose.edits.tightness = .loose; loose.take.words[9].end = loose.take.words[9].start + 0.6
    #expect(edit(loose, by: .rule) { $0.edits.tightness = .tight }.unreviewed == [9])
    // The file of an older version has no such field.
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(talk())) as? [String: Any])
    json["review"] = nil
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json)).review == nil)
    let kept = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(talk()))
    #expect(kept.needsReview)
}

@Test func fittingALengthIsReviewedToo() {
    var project = talk(); project.confirmCuts()
    let short = edit(project, by: .fitter) { $0.edits.keep[10] = false }
    #expect(short.unreviewed == [10] && short.reviewItems(short.unreviewed).first?.why == .fitted)
    // A short made before the first review doesn't slip through with cuts nobody saw.
    let hasty = edit(talk(), by: .fitter) { for word in $0.take.words { $0.edits.keep[word.id] = [1, 2].contains(word.id) } }
    #expect(hasty.unreviewed.isSuperset(of: [0, 4, 5, 10]))
}

@Test func undoKeepsWhatWasAlreadySeen() {
    let before = talk()
    var now = edit(before, by: .rule) { $0.edits.keep[2] = false }
    now.confirmCuts()
    var back = before
    back.carryReview(from: now)
    #expect(!back.needsReview)
    // Another clip's words can come to use the same numbers.
    var other = before; other.take.words[0].text = "Uh"
    other.carryReview(from: now)
    #expect(other.unreviewed == [0])
}

@Test func templatesNeedNoReview() {
    var project = talk(); project.template = Template.allCases[0]
    #expect(!project.needsReview)
}
