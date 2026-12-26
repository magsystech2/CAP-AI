import AVFoundation
import Foundation
import Speech
import Testing
@testable import KeelCore

/// Sound(silent 2 s) We left Um by eight
private func talk() -> Project {
    let parts: [(String, Double, Reason?, Kind)] = [("", 2.0, nil, .sound), ("We", 0.3, nil, .word), ("left", 0.3, nil, .word), ("Um", 0.3, .filler, .word), ("by", 0.3, nil, .word), ("eight", 0.3, nil, .word), ("", 2.0, nil, .sound)]
    var words: [Word] = [], at = 0.0
    for (text, length, auto, kind) in parts { words.append(Word(id: words.count, text: text, start: at, end: at + length, auto: auto, kind: kind)); at += length }
    var p = Project(title: "T", clip: Clip(file: "a.mov", info: SourceInfo(duration: at, width: 1080, height: 1920, fps: 30)), take: Take(words: words, duration: at), hasTranscript: true, hearsFillers: true)
    p.review = SeenCuts()
    return p
}
private func texts(_ p: Project, _ ids: Set<Int>) -> [String] { p.take.words.filter { ids.contains($0.id) }.map(\.text) }

@Test func splittingKeepsConfirmedCutsConfirmed() {
    var p = talk(); p.confirmCuts(); #expect(!p.needsReview)
    let before = p; p.divide(at: 1.0); p.noteCuts(since: before, by: .rule)
    #expect(!p.needsReview, "after split: unreviewed \(texts(p, p.unreviewed))")
}
@Test func splittingKeepsFittedCutsWaiting() {
    var p = talk(); p.confirmCuts()
    var before = p; p.edits.keep[5] = false; p.noteCuts(since: before, by: .fitter)
    #expect(texts(p, p.unreviewed) == ["eight"])
    before = p; p.divide(at: 1.0); p.noteCuts(since: before, by: .rule)
    #expect(texts(p, p.unreviewed) == ["eight"], "after split: unreviewed \(texts(p, p.unreviewed)) needsReview \(p.needsReview)")
}
@Test func splittingDoesNotConfirmAnUnseenCut() {
    // the second sound part is split later; the unseen filler must still wait
    var p = talk(); p.review = SeenCuts(seen: [4])
    #expect(texts(p, p.unreviewed) == ["Um"])
    let before = p; p.divide(at: 1.0); p.noteCuts(since: before, by: .rule)
    #expect(texts(p, p.unreviewed) == ["Um"], "after split: unreviewed \(texts(p, p.unreviewed)) needsReview \(p.needsReview)")
}

/// A long line isn't broken in the middle of a sentence.
@Test func longLinesEndWithTheirSentence() {
    func take(_ texts: [String]) -> Take { Take(words: texts.enumerated().map { Word(id: $0, text: $1, start: Double($0) * 0.3, end: Double($0 + 1) * 0.3) }, duration: Double(texts.count) * 0.3) }
    let clip = Clip(file: "a.mov", info: SourceInfo(duration: 60, width: 1080, height: 1920, fps: 30))
    var texts = [String](repeating: "word", count: 50); texts[9] = "one."; texts[29] = "two."
    #expect(take(texts).filmedScenes(clips: [clip]).map(\.first) == [0, 30])
    texts[29] = "word"; texts[43] = "then,"
    #expect(take(texts).filmedScenes(clips: [clip]).map(\.first) == [0, 44])
    #expect(take([String](repeating: "word", count: 130)).filmedScenes(clips: [clip]).map(\.first) == [0, 60, 120])
}

/// A soft "uh" comes from another guess, and nothing else does.
@Test func softFillersComeFromOtherGuesses() {
    func guess(_ text: String) -> AttributedString {
        var out = AttributedString(), at = 0.0
        for word in text.split(separator: " ") { var one = AttributedString(word + " "); one.audioTimeRange = .init(start: .init(seconds: at, preferredTimescale: 600), duration: .init(seconds: 0.3, preferredTimescale: 600)); out += one; at += 0.3 }
        return out
    }
    func pick(_ best: String, _ others: String...) -> String { String(Transcriber.fuller(guess(best), others.map(guess)).characters).trimmingCharacters(in: .whitespaces) }
    #expect(pick("Then, pour", "Then pour", "Then, uh, pour") == "Then, uh, pour")
    #expect(pick("Then, pour", "When, uh, pour", "Then uh pore") == "Then, pour")
    #expect(pick("Um, you", "you") == "Um, you")
    #expect(pick("", "uh") == "")
}
