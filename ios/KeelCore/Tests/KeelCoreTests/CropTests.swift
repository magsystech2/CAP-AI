import AVFoundation
import Foundation
import Testing
@testable import KeelCore

private func seen(_ faces: [Clip.Face]?) -> (Project, [Piece]) {
    var it = project("one two | three four | five six")
    it.clips[0].focusX = 0.5
    it.clips[0].focusY = 0.4
    it.clips[0].faces = faces
    let third = it.take.duration / 3
    return (it, (0..<3).map { Piece(clip: 0, span: Span(Double($0) * third, Double($0 + 1) * third)) })
}

@Test func theCropFollowsTheFaceFromPieceToPiece() {
    let long = seen(nil).0.take.duration
    let (it, pieces) = seen([.init(at: long * 0.1, x: 0.2, y: 0.4), .init(at: long * 0.9, x: 0.8, y: 0.4)])
    // Nobody is seen in the middle piece, so it stays where the first one was.
    #expect(it.aims(pieces).map(\.x) == [0.2, 0.2, 0.8])
}

@Test func theCropHoldsStillForSmallMoves() {
    let long = seen(nil).0.take.duration
    let (it, pieces) = seen([.init(at: long * 0.1, x: 0.53, y: 0.42), .init(at: long * 0.5, x: 0.46, y: 0.38), .init(at: long * 0.9, x: 0.55, y: 0.44)])
    #expect(it.aims(pieces) == Array(repeating: CGPoint(x: 0.5, y: 0.4), count: 3))
}

@Test func videosFromBeforeKeepTheirOneCrop() throws {
    let (it, pieces) = seen(nil)
    #expect(it.aims(pieces) == Array(repeating: CGPoint(x: 0.5, y: 0.4), count: 3))
    let text = String(decoding: try JSONEncoder().encode(it), as: UTF8.self)
    #expect(!text.contains("\"faces\""))
    #expect(try JSONDecoder().decode(Project.self, from: Data(text.utf8)) == it)
}

@Test func aFaceInTheSecondClipIsCountedFromItsOwnStart() {
    var it = project("one two")
    let first = it.clips[0], length = first.info.duration
    it.clips[0].faces = [.init(at: length / 2, x: 0.2, y: 0.4)]
    var second = Clip(file: "b.mov", info: first.info, start: length)
    second.faces = [.init(at: length / 2, x: 0.9, y: 0.4)]
    it.clips.append(second)
    #expect(it.aims([Piece(clip: 0, span: Span(0, length)), Piece(clip: 1, span: Span(length, length * 2)), Piece(clip: 7, span: Span(0, 1))]).map(\.x) == [0.2, 0.9, 0.5])
}

@Test func facesAreLookedForAlongTheTalking() {
    let short = Sight.along([Word(id: 0, text: "a", start: 5, end: 11, kind: .word)])
    #expect(short == [6, 8, 10])
    let long = (0..<1000).map { Word(id: $0, text: "a", start: Double($0) * 2, end: Double($0) * 2 + 1, kind: .word) }
    let many = Sight.along(long)
    #expect((40...48).contains(many.count))
    #expect(many.allSatisfy { at in long.contains { at >= $0.start && at <= $0.end } })
    #expect(Sight.along([]).isEmpty)
}

@Test func aNameWaitsForTheWords() throws {
    let words = say("hey friends this is it now ok")
    for (before, after) in [(Project.plainName + "Dec 26 at 1:31 AM", "hey friends this is it now"), ("My trip", "My trip")] {
        var it = project(Take.silent(words.duration))
        it.title = before
        it.deferredSpeech = true
        it.hasTranscript = false
        it.keepEverything()
        let clip = it.clips[0], used = it.use([(clip: clip, take: words, heard: true)])
        #expect(used)
        #expect(it.title == after)
    }
}

/// A wide video, red on the left and blue on the right, with someone on the left first and on the right later.
@Test func aTallVideoShowsWhereTheFaceIsInEachPiece() async throws {
    let folder = try workspace(), out = folder.appending(path: "out.mp4")
    defer { try? FileManager.default.removeItem(at: folder) }
    try await film(folder.appending(path: "main.mp4"), red: 220, green: 30, blue: 30, seconds: 4, halves: true)
    let info = try await Media.info(AVURLAsset(url: folder.appending(path: "main.mp4")))
    var clip = Clip(file: "main.mp4", info: info)
    clip.faces = [.init(at: 0.5, x: 0.2, y: 0.4), .init(at: 1.5, x: 0.2, y: 0.4), .init(at: 3.5, x: 0.8, y: 0.4)]
    clip.focusX = 0.2
    var it = Project(title: "t", clip: clip, take: .silent(info.duration), hasTranscript: false, hearsFillers: false)
    it.look.style = .off
    it.finish.shape = .tall
    let plan = CutPlan(pieces: [Piece(clip: 0, span: Span(0, 1.8)), Piece(clip: 0, span: Span(2.6, 4))])
    let cut = try await CutVideo.build(it, plan: plan, folder: folder, painter: CaptionPainter(), finish: it.finish, shortSide: 240)
    try await cut.export(to: out) { _ in }
    let first = try await color(AVURLAsset(url: out), at: 1), later = try await color(AVURLAsset(url: out), at: 2.6)
    #expect(first[0] > 150 && first[2] < 90, "The left, red: \(first)")
    #expect(later[2] > 150 && later[0] < 90, "The right, blue: \(later)")
}
