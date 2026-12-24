import Foundation
import Testing
@testable import KeelCore

@Test func silentFootageSurvivesMixedTimeline() {
    var p = project("hello there")
    let length = p.plan.length
    var second = p.clips[0]
    second.info.duration = 8
    p.add(second, .silent(8))
    #expect(abs(p.plan.length - length - 8) < 0.01)
    #expect(p.plan.pieces.last?.clip == 1)
}

@Test func silenceIsAProtectedShot() {
    let take = Take.silent(60)
    #expect(take.kept(Edits()) == [true])
    #expect(take.words.first?.auto == .shot)
}

@Test func savedStyleDoesNotCopyContent() throws {
    var first = project("one two")
    StudioAction.reel.apply(to: &first)
    StudioAction.blur.apply(to: &first)
    let saved = try JSONDecoder().decode(CreatorStyle.self, from: JSONEncoder().encode(CreatorStyle(first)))
    var other = project("different words")
    let original = other.take
    saved.apply(to: &other)
    #expect(other.take == original)
    #expect(other.finish.shape == .tall)
    #expect(other.finish.portraitBlur == true)
    #expect(other.finish.duckMusic == true)
    #expect(other.look.style == .pop)
}

@Test func cutawaySurvivesSaveAndLoad() throws {
    var p = project("one two")
    p.cutaway = Cutaway(file: "test.mov", start: 1, length: 3)
    let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
    #expect(restored.cutaway == p.cutaway)
}

@Test func shortSelectionsRespectLocks() {
    var p = project("One two. Three four.")
    let groups = p.shortGroups(seconds: 0.7)
    #expect(groups.count == 2)
    p.edits.locked.insert(0)
    #expect(p.isolate([2, 3]) == nil)
    #expect(p.isolate([0, 1]) != nil)
}

@Test func briefMatchesRankBeforeUnrelatedTakes() {
    var p = project("hello world")
    let other = project("fresh coffee")
    p.add(other.clips[0], other.take)
    p.brief = "fresh coffee"
    #expect(p.rankedTakes() == [1, 0])
}

@Test func subtitlesFollowKeptWords() {
    var p = project("coffee tea")
    p.edits.keep[0] = false
    let text = p.subtitleText()
    #expect(text.contains(" --> "))
    #expect(text.contains("tea"))
    #expect(!text.contains("coffee"))
}

@Test func musicDuckingMergesOverlaps() {
    let p = project("hello there")
    let spans = p.speechWindows(p.plan, voices: [Span(0.1, 1)])
    #expect(spans.count == 1)
    #expect(spans.first?.end == 1)
}

@Test func equalPartsCoverEditedDuration() {
    let parts = OutputParts.equal(3).ranges(duration: 526)
    #expect(parts.count == 3)
    #expect(parts.first?.lowerBound == 0)
    #expect(parts.last?.upperBound == 526)
    for (left, right) in zip(parts, parts.dropFirst()) {
        #expect(left.upperBound == right.lowerBound)
        #expect(abs(left.upperBound - left.lowerBound - 526.0 / 3) < 0.00001)
    }
}

@Test func fixedDurationKeepsRemainder() {
    #expect(OutputParts.interval(60).ranges(duration: 125) == [0.0..<60.0, 60.0..<120.0, 120.0..<125.0])
    #expect(OutputParts.interval(60).ranges(duration: 120).count == 2)
}

@Test func chaptersValidateAndSort() {
    #expect(OutputParts.chapters([8, 3]).ranges(duration: 10) == [0.0..<3.0, 3.0..<8.0, 8.0..<10.0])
    #expect(OutputParts.chapters([3, 3]).ranges(duration: 10).isEmpty)
    #expect(OutputParts.chapters([11]).ranges(duration: 10).isEmpty)
    #expect(OutputParts.chapters([.nan]).ranges(duration: 10).isEmpty)
}

@Test func rejectInvalidOrExcessiveOutput() {
    #expect(OutputParts.equal(0).ranges(duration: 3).isEmpty)
    #expect(OutputParts.equal(10).ranges(duration: 0.5).isEmpty)
    #expect(OutputParts.interval(1).ranges(duration: 121).isEmpty)
    #expect(OutputParts.interval(0).ranges(duration: 4).isEmpty)
    #expect(OutputParts.equal(2).ranges(duration: .infinity).isEmpty)
}

@Test func aSliverAtTheEndJoinsTheLastPart() {
    #expect(OutputParts.interval(60).ranges(duration: 120.03) == [0.0..<60.0, 60.0..<120.03])
}

@Test func onlyAnImportWithoutAProjectIsUnfinished() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ProjectStore(folder: folder)
    #expect(!store.isUnfinished)
    store.markUnfinished()
    #expect(store.isUnfinished)
    try Data("{}".utf8).write(to: folder.appending(path: "project.json"))
    #expect(!store.isUnfinished)
}
