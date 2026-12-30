import Foundation
import Testing
@testable import KeelCore

/// One word every 0.3s. "|" is a one-second pause.
func say(_ line: String) -> Take {
    var at = 0.0
    var timed: [WordTimes.Timed] = []
    for text in line.split(separator: " ") {
        if text != "|" { timed.append(.init(text: String(text), start: at, end: at + 0.3)) }
        at += text == "|" ? 1 : 0.3
    }
    return Take(words: WordTimes.words(timed, duration: at), duration: at)
}
func marked(_ line: String, _ reason: Reason) -> String {
    say(line).words.filter { $0.auto == reason && $0.kind == .word }.map(\.text).joined(separator: " ")
}

@Test func fillersComeFromTheClosedList() {
    #expect(marked("Um, so I like, you know, uh hmm it", .filler) == "Um, you know, uh hmm")
}

@Test(arguments: [
    ("this bottle keeps water cold all day long", ""),
    ("very very good and very very cold", ""),
    ("It's really light. | its really light so I take it", "It's really light."),
    ("it does not leak at all | it does not leak", "it does not leak at all"),
    ("the first thing I love is that it keeps | the first thing I love is that it keeps water cold", "the first thing I love is that it keeps"),
    ("it keeps water it keeps water it keeps water cold", "it keeps water it keeps water"),
    ("the lid um wait let me start again | the lid seals tight", "the lid wait let me start again"),
    ("wait until you see the lid", ""),
    ("the first tip is to use light near a window. The second tip is to hold steady", ""),
    ("I want one for home then we drove to work and I want one there", ""),
    // Cutting only the words they share would leave "then we drove to work" on its own.
    ("I want one for home then we drove to work. | I want one for home and more", ""),
    ("I take it to work every day. | I take it every single day to work", "I take it to work every day."),
]) func retakes(line: String, expected: String) { #expect(marked(line, .retake) == expected) }

func project(_ line: String) -> Project { project(say(line)) }
func project(_ take: Take) -> Project {
    // 1000 fps keeps frame rounding out of the way.
    Project(title: "t", clip: Clip(file: "a.mov", info: SourceInfo(duration: take.duration, width: 1080, height: 1920, fps: 1000)), take: take, hasTranscript: true, hearsFillers: true)
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0021 }
func captionWords(_ project: Project) -> [String] { project.captions(project.plan).flatMap(\.parts).map(\.text) }

@Test func pausesAreShortenedNotRemoved() {
    let it = project("look | here"), pieces = it.plan.pieces, pause = it.take.words[1]
    #expect(pieces.count == 2)
    #expect(near(pieces[0].span.end, pause.start + 0.1) && near(pieces[1].span.start, pause.end - 0.1))
}

@Test func lockAndTightnessAndTaps() {
    let take = say("look | um here")
    var edits = Edits()
    let pause = take.words[1], um = take.words[2]
    edits.toggle(um, kept: edits.keeps(um))
    #expect(edits.keeps(um))
    edits.tightness = .tight
    #expect(edits.keeps(um)) // a person's choice survives a new tightness
    edits.toggle(um, kept: edits.keeps(um))
    #expect(edits.keep.isEmpty)
    edits.locked.insert(pause.id)
    edits.toggle(pause, kept: true)
    for level in Tightness.allCases { edits.tightness = level; #expect(edits.keeps(pause)) }
}

@Test func fixingAWordChangesTextOnly() {
    var it = project("this is keal | it cuts")
    let before = it.plan
    it.edits.fixed[2] = "Keel"
    #expect(it.plan == before)
    #expect(captionWords(it) == ["this", "is", "Keel", "it", "cuts"])
}

@Test func droppedWordsNeverReachCaptions() {
    let it = project("um the lid | the lid seals tight today for real friends")
    let plan = it.plan, captions = it.captions(plan)
    #expect(!captionWords(it).contains("um"))
    #expect(captions.allSatisfy { $0.parts.count <= 5 && $0.end <= plan.length + 1e-6 })
    #expect(zip(captions, captions.dropFirst()).allSatisfy { $0.end <= $1.start + 1e-9 })
}

@Test func clocksRoundTrip() {
    let plan = CutPlan(pieces: [Piece(clip: 0, span: Span(4, 6)), Piece(clip: 0, span: Span(1, 2))])
    #expect(plan.output(at: 5) == 1 && plan.output(at: 1.5) == 2.5 && plan.output(at: 3) == 0)
    #expect(plan.source(at: 0.5) == 4.5 && plan.source(at: 2.5) == 1.5)
    for hair in [-0.0001, 0, 0.0001] { #expect(near(plan.output(at: plan.source(at: 2 + hair)), 2)) } // stays put at a join
    let fast = CutPlan(pieces: plan.pieces, speed: 2)
    #expect(fast.length == 1.5 && fast.output(at: 5) == 0.5 && fast.source(at: 0.5) == 5)
}

@Test func aShortPauseGoesWithTheWordsAroundIt() {
    let timed: [WordTimes.Timed] = [.init(text: "um", start: 0, end: 0.3), .init(text: "um", start: 0.7, end: 1), .init(text: "look", start: 1, end: 1.5)]
    var it = project(Take(words: WordTimes.words(timed, duration: 1.5), duration: 1.5))
    #expect(it.plan.pieces.map(\.span) == [Span(1, 1.5)])
    let pause = it.take.words[1]
    it.edits.toggle(pause, kept: it.take.kept(it.edits)[1])
    #expect(it.take.kept(it.edits) == [false, true, false, true])
}

@Test func scenesMoveSplitAndTrim() {
    var it = project("one two | three four | five six")
    let length = it.plan.length
    #expect(it.scenes.count == 3)
    it.moveScenes(IndexSet(integer: 2), to: 0)
    #expect(captionWords(it) == ["five", "six", "one", "two", "three", "four"])
    #expect(near(it.plan.length, length))
    it.split(at: it.take.words.first { $0.text == "two" }!.id)
    #expect(it.scenes.count == 4 && near(it.plan.length, length))
    it.moveScenes(IndexSet(integer: 2), to: 4)
    #expect(captionWords(it) == ["five", "six", "one", "three", "four", "two"])
    it.trim(it.scenes[0].id, start: 0.1)
    #expect(near(it.plan.length, length - 0.1))
}

@Test func aSceneCanGoAndComeBack() {
    var it = project("one two | three four"); let full = it.plan
    it.keep(it.scenes[0], false)
    #expect(captionWords(it) == ["three", "four"])
    it.keep(it.scenes[0], true)
    #expect(it.plan == full)
    var bad = project("the first thing I love is that it keeps | the first thing I love is that it keeps water cold")
    bad.keep(bad.scenes[0], true)
    #expect(captionWords(bad).filter { $0 == "love" }.count == 2)
}

@Test func anotherClipJoinsTheEnd() {
    var it = project("one two | three"); let first = it.plan.length
    it.moveScenes(IndexSet(integer: 1), to: 0)
    let more = say("four | five")
    it.add(Clip(file: "b.mov", info: SourceInfo(duration: more.duration, width: 1920, height: 1080, fps: 1000)), more)
    #expect(captionWords(it) == ["three", "one", "two", "four", "five"])
    #expect(it.plan.pieces.map(\.clip) == [0, 0, 1, 1])
    #expect(near(it.plan.length, first + project(more).plan.length))
    #expect(Set(it.take.words.map(\.id)).count == it.take.words.count)
}

@Test func shorteningKeepsTheHookAndLocks() {
    var it = project("Stop scrolling now. | this lid is very nice. | my bag stays nice again. | the link is below.")
    let lines = it.take.sentences(it.edits, clips: it.clips)
    #expect(lines.count == 4)
    let texts = lines.map { $0.map(\.text).joined(separator: " ") }
    it.edits.locked.insert(lines[2].first!.id)
    it.edits = Shortener.choose(it, lines: lines, order: Shortener.guess(texts), target: it.plan.length - 0.5)
    let said = captionWords(it).joined(separator: " ")
    #expect(said.contains("Stop scrolling") && said.contains("link is below") && said.contains("nice again") && !said.contains("very nice"))
}

@Test func aShotIsWhatTalkingIsNot() {
    let talk = [Sight.Seen](repeating: .init(face: true, hand: false), count: 4)
    #expect(Sight.isShot([.init(face: true, hand: true), .init(face: true, hand: true), .init(face: true, hand: false)], usual: talk))
    #expect(Sight.isShot([.init(face: false, hand: false), .init(face: false, hand: false)], usual: talk))
    #expect(!Sight.isShot(talk, usual: talk))
    #expect(!Sight.isShot([.init(face: false, hand: false), .init(face: false, hand: false)], usual: []))
}

@Test func projectsFromTheFirstVersionStillOpen() throws {
    let old = """
    {"id":"6F1C4E0E-7C0B-4E0E-9A55-0D7F2E1B0C11","title":"Take","created":0,"file":"source.mov","info":{"duration":1,"width":1080,"height":1920,"fps":30},
     "take":{"duration":1,"words":[{"id":0,"text":"hi","start":0,"end":1,"kind":"word"}]},"edits":{"tightness":"tight","keep":{"0":true},"locked":[0],"fixed":{"0":"Hi"}},
     "look":{"style":"pop","place":"top","size":"large"},"hasTranscript":true,"hearsFillers":true}
    """
    let it = try JSONDecoder().decode(Project.self, from: Data(old.utf8))
    #expect(it.clips.first?.file == "source.mov" && it.edits.tightness == .tight && it.edits.text(it.take.words[0]) == "Hi" && it.look.style == .pop)
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(it)) == it)
}

func tones(noise: Float) -> [Float] {
    var seed: UInt64 = 1
    return (0..<64000).map { index in
        seed = seed * 16807 % 2147483647
        let at = Float(index) / 16000
        let hiss = (Float(seed) / 2147483648 - 0.5) * noise
        return hiss + ((at > 0.5 && at < 1.5) || (at > 2.5 && at < 3.5) ? 0.3 * sinf(at * 2 * .pi * 400) : 0)
    }
}

@Test(arguments: [0, 0.01, 0.03] as [Float]) func roomToneDoesNotHideAPause(noise: Float) {
    let sounds = WordTimes.findSounds(tones(noise: noise), rate: 16000)
    #expect(sounds.count == 2)
    #expect(abs(sounds[0].end - 1.5) < 0.03 && abs(sounds[1].start - 2.5) < 0.03)
}

@Test func strayWordsGoAndUnheardSoundsShow() {
    let placed = WordTimes.place([RawWord("a", 1), RawWord("b", 1.5), RawWord("c", 4.1), RawWord("ghost", 7)],
                                 on: [Span(1, 2), Span(4, 5), Span(9, 9.5)])
    #expect(placed.map(\.text) == ["a", "b", "c", ""])
    #expect(placed.map(\.start) == [1, 1.5, 4, 9])
}

@Test func emptyAudioIsSafe() {
    #expect(WordTimes.take(raw: [], pcm: [], rate: 16000).words.isEmpty)
    #expect(!WordTimes.take(raw: [], pcm: [Float](repeating: 0, count: 32000), rate: 16000).hasWords)
}

@Test func aVideoWithoutTalkingIsNotCutToNothing() {
    // A real 71 second screen recording came out 0:00 long.
    for blips in [[], [WordTimes.Timed(text: "", start: 30, end: 30.2)]] as [[WordTimes.Timed]] {
        var it = project(Take(words: WordTimes.words(blips, duration: 71), duration: 71))
        #expect(near(it.plan.length, 71))
        it.edits.toggle(it.take.words[0], kept: true)
        #expect(it.plan.length < 71)
    }
    #expect(project("look | here").plan.length < project("look | here").original.length)
}

@Test func aCaptionCanBeRewritten() {
    var it = project("welcome to the store"); let before = it.plan, ids = it.captions(before)[0].parts.map(\.id)
    it.rewrite(ids, as: "welcome to our big store")
    #expect(captionWords(it) == ["welcome", "to", "our", "big store"] && it.plan == before)
    it.rewrite(ids, as: "hello")
    #expect(captionWords(it) == ["hello"] && it.plan == before)
    #expect(project("um hey friends this is it now ok").openingWords == "hey friends this is it now")
}

@Test func zoomsMoveAsNamed() {
    var look = Finish()
    #expect(look.scale(near: true, wasNear: false, at: 1, length: 2) == 1)
    look.zoom = .punch; #expect(look.scale(near: true, wasNear: false, at: 0, length: 2) == 1.1)
    look.zoom = .smooth; #expect(look.scale(near: true, wasNear: false, at: 0, length: 2) == 1 && look.scale(near: true, wasNear: false, at: 1, length: 2) == 1.1)
    look.zoom = .push; #expect(look.scale(near: false, wasNear: false, at: 0, length: 4) == 1 && look.scale(near: false, wasNear: false, at: 4, length: 4) == 1.1)
}

@Test func versionTwoLooksStillOpen() throws {
    let it = try JSONDecoder().decode(Finish.self, from: Data(#"{"zoom":"strong","shape":"1:1","whole":false,"mirror":true,"speed":1.5,"brightness":0,"contrast":1,"saturation":1}"#.utf8))
    #expect(it.zoom == .punch && it.strongZoom && it.mirror && it.speed == 1.5)
    let text = try JSONDecoder().decode(Overlay.self, from: Data(#"{"id":"6F1C4E0E-7C0B-4E0E-9A55-0D7F2E1B0C11","kind":"text","text":"hi","x":0.5,"y":0.2,"size":0.1,"start":1,"length":3}"#.utf8))
    #expect(text.back == .shadow && text.motion == .none)
}

@Test func effectsAreShortAndNeverClip() {
    for effect in Effect.allCases {
        let sound = effect.samples()
        #expect(sound.count > 1000 && sound.count < 48000 * 2 && sound.allSatisfy { abs($0) <= 1 } && sound.contains { abs($0) > 0.3 })
        #expect(abs(sound.last!) < 0.02)
    }
}

// MARK: Brief

func briefed(_ line: String, _ brief: String) -> Project { var it = project(line); it.brief = brief; return it }

@Test func aBriefSplitsIntoLines() {
    #expect(BriefLine.split("Dark circles by noon. Is it heavy? No! \n\n It is.\nLasts 1.5 days") == ["Dark circles by noon.", "Is it heavy?", "Lasts 1.5 days"]) // "No!" and "It is." have nothing to look for
    let long = (1...50).map { "point number \($0)" }.joined(separator: "\n")
    #expect(BriefLine.split(long).count == BriefLine.limit && BriefLine.unchecked(long) == 10)
    #expect(BriefLine.unchecked("Dark circles by noon.") == 0)
}

@Test(arguments: [
    ("dark circles by noon", "I always had dark circles showing again by noon every day", true),
    ("dark circles by noon", "every concealer I owned creased by noon", false), // only "noon" is shared
    ("dark circles by noon", "by noon my circles went dark", false), // the order matters
    ("dark circles by noon", "it was dark. my circles are gone", false), // one word from each of two sentences
    ("Waterproof!", "and it is waterproof too", true),
]) func aBriefLineIsKept(line: String, said: String, kept: Bool) {
    #expect(briefed(said, line).briefLines.map(\.isKept) == [kept])
}

@Test func aMissingBriefLineComesBack() {
    var it = briefed("the um cap does not leak. | it is blue. | um so it stays dry", "the cap does not leak")
    let line = it.take.words.prefix(6).filter { $0.auto != .filler }.map(\.id), last = it.take.words.last!.id
    for id in line + [last] { it.edits.keep[id] = false }
    #expect(line.count == 5 && it.briefLines.map(\.state) == [.missing])
    let back = it.restoring("the cap does not leak")
    #expect(back?.keep == Dictionary(uniqueKeysWithValues: line.map { ($0, true) }).merging([last: false]) { $1 })
    it.edits = back ?? it.edits
    #expect(it.briefLines.map(\.isKept) == [true])
    #expect(captionWords(it).filter { $0 == "um" }.isEmpty)
}

@Test func aLineNeverSaidIsNotInvented() {
    let it = briefed("the lid seals tight. | the lid seals tight today", "free shipping worldwide")
    #expect(it.restoring("free shipping worldwide") == nil)
}

@Test func shorteningKeepsTheBrief() {
    let said = "Stop scrolling now. | this lid is very nice. | my bag stays nice again. | the link is below."
    func shortened(_ brief: String) -> Project {
        var it = briefed(said, brief)
        // The lid line is ranked last, so it goes first.
        it.edits = Shortener.choose(it, lines: it.take.sentences(it.edits, clips: it.clips), order: [0, 3, 2, 1], target: it.plan.length - 0.5)
        return it
    }
    #expect(!captionWords(shortened("")).contains("lid"))
    let it = shortened("a very nice lid.\nlid very nice")
    #expect(captionWords(it).contains("lid") && !captionWords(it).contains("bag"))
}

@Test func projectsWithoutABriefStillOpen() throws {
    var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(briefed("hi there", "say hi"))) as? [String: Any])
    #expect(fields.removeValue(forKey: "brief") as? String == "say hi")
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: fields)).brief == "")
}

// MARK: Receipt

@Test func theReceiptCountsSecondsByReason() {
    var it = project("look | um here")
    #expect(it.removed.map(\.text) == ["1 filler (0.3s)", "1 pause (0.7s)"]) // 0.88s of quiet, less two 0.1s breaths
    it.putBack(.filler)
    #expect(it.removed.map(\.reason) == [.pause] && captionWords(it) == ["look", "um", "here"])
    #expect(it.edits.keep == [2: true])
    var retake = project("It's really light. | its really light so I take it")
    #expect(retake.removed.map(\.text) == ["1 pause (0.7s)", "1 retake (1.0s)"])
    retake.putBack(.retake)
    #expect(captionWords(retake).prefix(3) == ["It's", "really", "light."])
}

@Test func puttingPausesBackLeavesHandCutsAlone() {
    var it = project("look | um here | friends")
    let here = it.take.words.first { $0.text == "here" }!
    it.edits.keep[here.id] = false
    it.putBack(.pause)
    #expect(it.removed.map(\.reason) == [.filler])
    #expect(it.edits.keep[here.id] == false && captionWords(it) == ["look", "friends"])
}

// MARK: Asides

let aside = "anyway I already said the lid keeps it cold"
func asides(_ it: Project) -> [Shortener.Aside] {
    let texts = it.take.sentences(it.edits, clips: it.clips).map { $0.filter { $0.kind == .word }.map(\.text).joined(separator: " ") }
    return Shortener.asides(it, order: Shortener.guess(texts))
}

@Test func anAsideIsListedBetweenTheOpeningAndTheEnding() {
    var it = project("Stop scrolling now. | \(aside). | the link is below.")
    let before = it
    #expect(asides(it).map(\.text) == [aside + "."])
    #expect(it == before)
    it.edits.locked.insert(it.take.words.first { $0.text == "anyway" }!.id)
    #expect(asides(it).isEmpty)
    #expect(asides(project("Stop scrolling now. | the link is below.")).isEmpty)
    #expect(asides(project("Stop scrolling now. | one two. | three four. | five six. | seven eight. | nine ten. | red blue. | the link is below.")).count == 5)
}

@Test func anAsideNeverTakesABriefLineWithIt() {
    var it = briefed("Stop scrolling now. | this bottle keeps it cold all day. | um \(aside). | the link is below.", "keeps it cold")
    let listed = asides(it)
    let row = listed.first { $0.text == aside + "." }
    #expect(row != nil && listed.count == 2)
    for id in row?.ids ?? [] { it.edits.keep[id] = false }
    #expect(it.briefLines.map(\.isKept) == [true] && !captionWords(it).contains("anyway"))
    // The other sentence now carries the brief line alone, so it is no longer spare.
    #expect(asides(it).isEmpty && listed.filter { $0 != row }.allSatisfy { !Shortener.canStillCut($0, from: it) })
    for id in row?.ids ?? [] { it.edits.keep[id] = true }
    #expect(captionWords(it).contains("anyway") && !captionWords(it).contains("um"))
    #expect(asides(briefed("Stop scrolling now. | \(aside). | the link is below.", "keeps it cold")).isEmpty)
}

@Test func aShotIsNeverAnAside() {
    // One shot between two sentences, and one inside "my bag, stays dry".
    var it = project("Stop scrolling now. | \(aside). | my bag | stays dry. | the link is below.")
    let pauses = it.take.words.indices.filter { it.take.words[$0].kind == .pause }, shots = [pauses[1], pauses[2]]
    for shot in shots { it.take.words[shot].auto = .shot }
    let listed = asides(it), ids = Set(shots.map { it.take.words[$0].id })
    #expect(listed.contains { $0.text == aside + "." } && !listed.contains { $0.text.contains("bag") })
    #expect(ids.isDisjoint(with: listed.flatMap(\.ids)))
    for id in listed.flatMap(\.ids) { it.edits.keep[id] = false }
    let kept = it.take.kept(it.edits)
    #expect(shots.allSatisfy { kept[$0] })
}

@Test func editingByHandStartsWithNothingCut() {
    var project = project(Take(words: [
        Word(id: 0, text: "um", start: 0, end: 0.4, auto: .filler), Word(id: 1, text: "", start: 0.4, end: 2.4, auto: .pause, kind: .pause),
        Word(id: 2, text: "hello", start: 2.4, end: 4)], duration: 4))
    #expect(!project.removed.isEmpty)
    project.keepEverything()
    #expect(project.removed.isEmpty)
    #expect(abs(project.plan.length - project.original.length) < 0.05)
    project.edits.toggle(project.take.words[0], kept: true)
    #expect(project.removed.map { $0.reason } == [Reason.filler])
}

@Test func aVideoWithoutTalkingCanBeCutByHand() {
    var it = project(Take(words: [Word(id: 0, text: "", start: 0, end: 12, auto: .pause, kind: .pause)], duration: 12))
    it.keepEverything()
    it.divide(at: 4)
    it.divide(at: 9)
    #expect(it.scenes.map(\.first) == [0, 1, 2])
    #expect(abs(it.plan.length - 12) < 0.05)
    it.keep(it.scenes[1], false)
    #expect(it.plan.pieces.count == 2)
    #expect(abs(it.plan.length - 7) < 0.05) // exactly 4 to 9 is gone
    it.keep(it.scenes[1], true)
    #expect(abs(it.plan.length - 12) < 0.05)
    it.divide(at: 4.05)
    #expect(it.scenes.count == 3) // too close to an edge
}

@Test func dividingKeepsEveryEditOnItsOwnWord() {
    var it = project(Take(words: [
        Word(id: 0, text: "one", start: 0, end: 1), Word(id: 1, text: "", start: 1, end: 5, auto: .pause, kind: .pause),
        Word(id: 2, text: "two", start: 5, end: 6), Word(id: 3, text: "three", start: 6, end: 7), Word(id: 4, text: "four", start: 7, end: 8)], duration: 8))
    it.edits.fixed[2] = "TWO"; it.edits.locked = [3]; it.edits.keep[4] = false
    let before = it.plan.length
    it.divide(at: 3)
    #expect(it.take.words.map(\.id) == Array(0...5))
    #expect(it.edits.text(it.take.words[3]) == "TWO")
    #expect(it.edits.locked == [4])
    #expect(it.edits.keep[5] == false)
    #expect(it.take.line(it.edits) == "one TWO three")
    #expect(abs(it.plan.length - before) < 0.05)
    #expect(!it.canDivide(at: 5.5)) // never inside a word
}
