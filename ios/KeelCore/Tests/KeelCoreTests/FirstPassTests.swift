import Foundation
import Testing
@testable import KeelCore

private func talk() -> Project {
    let parts: [(String, Double, Reason?, Kind)] = [("Um", 0.3, .filler, .word), ("We", 0.3, nil, .word), ("left", 0.3, nil, .word), ("", 1.2, .pause, .pause),
        ("by", 0.3, .retake, .word), ("eight", 0.3, .retake, .word), ("", 0.2, .pause, .pause), ("by", 0.3, nil, .word), ("eight", 0.3, nil, .word), ("", 1.0, .pause, .pause), ("Bye", 0.3, nil, .word)]
    var words: [Word] = [], at = 0.0
    for (text, length, auto, kind) in parts { words.append(Word(id: words.count, text: text, start: at, end: at + length, auto: auto, kind: kind)); at += length }
    return Project(title: "Test", clip: Clip(file: "a.mov", info: SourceInfo(duration: at, width: 1080, height: 1920, fps: 30)), take: Take(words: words, duration: at), hasTranscript: true, hearsFillers: true)
}

@Test func firstPassMatchesTheAutomaticCut() {
    let auto = talk()
    #expect(!auto.wantsFirstPass)
    var manual = talk(); manual.keepEverything()
    #expect(manual.wantsFirstPass && manual.removed.isEmpty)
    let pass = manual.firstPass()
    #expect(pass.edits == auto.edits && pass.length == auto.plan.length && pass.removed == auto.removed)
    #expect(pass.cuts == [0, 3, 4, 5, 6, 9])
    manual.edits = pass.edits
    #expect(!manual.wantsFirstPass && manual.firstPass().cuts.isEmpty)
}

@Test func firstPassLeavesWhatThePersonDecided() {
    var project = talk(); project.keepEverything()
    project.edits.keep[10] = false
    project.edits.locked.insert(3)
    let pass = project.firstPass(leaving: [4, 5, 6])
    #expect(pass.edits.keep[10] == false && !pass.cuts.contains(10))
    #expect(pass.cuts.isDisjoint(with: [3, 4, 5, 6]) && pass.cuts.contains(0))
    #expect(!pass.removed.contains { $0.reason == .retake })
}

@Test func cuttingOneFillerByHandKeepsTheOffer() {
    var project = talk(); project.keepEverything()
    project.edits.toggle(project.take.words[0], kept: true)
    #expect(project.wantsFirstPass && !project.firstPass().cuts.contains(0))
    #expect(!project.firstPass().removed.contains { $0.reason == .filler })
}

@Test func aLineComesBackWhole() {
    var project = talk()
    let scene = project.scenes[0], ids = project.take.words(in: scene).map(\.id)
    project.keep(scene, false)
    #expect(zip(project.take.words, project.take.kept(project.edits)).allSatisfy { !ids.contains($0.id) || !$1 })
    project.restore(scene)
    #expect(zip(project.take.words, project.take.kept(project.edits)).allSatisfy { !ids.contains($0.id) || $1 })
}
