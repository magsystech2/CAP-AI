import Foundation
import Testing
@testable import KeelCore

private func id(_ text: String, in p: Project) -> Int { p.take.words.first { $0.text == text }!.id }
private func start(_ text: String, in p: Project) -> Double { p.take.words.first { $0.text == text }!.start }
private func said(_ p: Project) -> String { p.take.line(p.edits) }

@Suite struct Ends {
    let talk = "One two three. | Four five six. | Seven eight nine."

    @Test func theVideoStartsWithTheWordUnderTheLine() {
        var p = project(talk)
        p.trim(to: .start, at: start("five", in: p) + 0.2)
        #expect(said(p) == "five six. Seven eight nine.")
        #expect(near(p.plan.pieces[0].span.start, start("five", in: p)))
    }

    @Test func theVideoEndsWithTheWordThatHasBegun() {
        var p = project(talk)
        p.trim(to: .end, at: start("five", in: p) + 0.05)
        #expect(said(p) == "One two three. Four five")
        #expect(near(p.plan.pieces.last!.span.end, start("six.", in: p)))
        // At the very start of a word, that word was never heard.
        p = project(talk)
        p.trim(to: .end, at: start("five", in: p))
        #expect(said(p) == "One two three. Four")
    }

    @Test func aWordFromTheMenuStays() {
        var p = project(talk)
        p.trim(to: .start, with: id("two", in: p))
        p.trim(to: .end, with: id("eight", in: p))
        #expect(said(p) == "two three. Four five six. Seven eight")
    }

    @Test func silenceIsCutRightThere() {
        var p = project(Take.silent(10))
        p.trim(to: .start, at: 2.5)
        #expect(near(p.plan.length, 7.5) && near(p.plan.pieces[0].span.start, 2.5))
        p.trim(to: .end, at: 8)
        #expect(near(p.plan.length, 5.5) && near(p.plan.pieces.last!.span.end, 8))
        // Each part that went is a piece of its own and can be put back.
        #expect(p.take.words.map { p.edits.keeps($0) } == [false, true, false])
        // Too near the edge to divide: nothing worth cutting.
        #expect(!p.canTrim(to: .start, at: 2.53) && !p.canTrim(to: .end, at: 7.97))
    }

    @Test func theOrderOfTheCutCounts() {
        var p = project(talk)
        p.moveScenes(IndexSet(integer: 2), to: 0)
        let first = p
        p.trim(to: .start, at: start("two", in: p) + 0.1)
        #expect(Set(p.plan.pieces.map { $0.span.start < start("Seven", in: p) - 0.2 }) == [true])
        #expect(said(p) == "two three. Four five six.")
        p = first
        p.trim(to: .end, at: start("two", in: p) + 0.1)
        #expect(said(p) == "One two Seven eight nine.")
    }

    @Test func lockedWordsStay() {
        var p = project(talk)
        p.edits.locked = [id("two", in: p)]
        p.trim(to: .start, with: id("Seven", in: p))
        #expect(said(p) == "two Seven eight nine.")
        var quiet = project(Take.silent(10))
        quiet.edits.locked = [0]
        #expect(!quiet.canTrim(to: .start, at: 5) && !quiet.canTrim(to: .end, at: 5))
    }

    @Test func thereIsAlwaysSomethingLeft() {
        var p = project(talk)
        let end = p.take.duration
        #expect(!p.canTrim(to: .start, at: 0.1) && !p.canTrim(to: .end, at: end - 0.1))
        #expect(p.canTrim(to: .start, at: end - 0.1) && p.canTrim(to: .end, at: 0.1))
        // The line at the end of a cut whose last words are out.
        p.trim(to: .end, with: id("two", in: p))
        #expect(!p.canTrim(to: .start, at: end - 0.1))
        let before = p
        p.trim(to: .start, at: end - 0.1)
        #expect(p == before)
        // Quiet after the last word goes with it.
        var trailing = project("One two three. |")
        trailing.edits.tightness = .loose
        #expect(!trailing.canTrim(to: .start, at: trailing.take.duration - 0.05))
    }

    @Test func aTrimByHandGoesWithItsWords() {
        var p = project(talk)
        p.trim(0, start: 0.4)
        p.trim(p.scenes.last!.id, end: 0.4)
        p.trim(to: .start, with: id("three.", in: p))
        p.trim(to: .end, with: id("Seven", in: p))
        #expect(near(p.plan.pieces[0].span.start, start("three.", in: p)))
        #expect(near(p.plan.pieces.last!.span.end, start("eight", in: p)))
    }

    @Test func cutsOutsideNeedNoLook() {
        var p = project("Um, one two three. | Four um five six.")
        p.review = SeenCuts()
        #expect(p.unreviewed.count == 2 || p.unreviewed.count == 3)
        p.trim(to: .start, with: id("Four", in: p))
        #expect(p.take.words.filter { p.unreviewed.contains($0.id) }.map(\.text) == ["um"])
        // Words taken out to fit a length, too.
        var fitted = project(talk)
        fitted.review = SeenCuts(made: [0, 1])
        (fitted.edits.keep[0], fitted.edits.keep[1]) = (false, false)
        #expect(fitted.unreviewed.isSuperset(of: [0, 1]))
        fitted.trim(to: .start, with: id("Four", in: fitted))
        #expect(fitted.unreviewed.isDisjoint(with: [0, 1]))
    }

    @Test func theButtonKnowsWhatATrimDoes() {
        var moved = project(talk), locked = project(talk), cut = project("Um, one. | Two um, three. | Four.")
        moved.moveScenes(IndexSet(integer: 2), to: 0)
        locked.edits.locked = [id("One", in: locked), id("nine.", in: locked)]
        for word in cut.take.words where ["Two", "Four."].contains(word.text) { cut.edits.keep[word.id] = false }
        for p in [project(talk), moved, locked, cut, project(Take.silent(4))] {
            let reach = p.reach
            for end in [Project.End.start, .end] {
                for time in stride(from: 0, through: p.take.duration, by: 0.05) {
                    var next = p
                    next.trim(to: end, at: time)
                    #expect(p.canTrim(to: end, at: time, reach: reach) == (next.edits != p.edits), "\(end) at \(time)")
                }
            }
        }
    }

    @Test func pausesOutsideStayOutside() {
        // The long pauses between the lines are cut by themselves.
        var p = project(talk)
        let pauses = p.take.words.filter { $0.auto == .pause }.map(\.id)
        #expect(pauses.count >= 2 && p.removed.map(\.count) == [pauses.count])
        p.trim(to: .start, with: id("Four", in: p))
        #expect(p.removed.map(\.count) == [pauses.count - 1])
        let starts = p.plan.pieces[0].span.start
        p.putBack(.pause)
        #expect(abs(p.plan.pieces[0].span.start - starts) < 0.2 && !p.edits.keeps(p.take.words[pauses[0]]))
        #expect(p.edits.keeps(p.take.words[pauses[1]]) && p.removed.isEmpty)
        // With all of them back, the first cut is offered again, whatever went with the start.
        #expect(p.wantsFirstPass && p.firstPass().removed.map(\.count) == [pauses.count - 1])
        // The same goes for the end, and for an um out there.
        p = project("One two. | Um, three four. | Um, five six.")
        p.trim(to: .end, with: id("two.", in: p))
        #expect(p.removed.isEmpty)
        for reason in [Reason.pause, .filler, .retake] { p.putBack(reason) }
        #expect(said(p) == "One two.")
        // An um or a silence nobody took out by hand still comes back, at the start too.
        p = project("Um, | one two. | Three four.")
        p.putBack(.filler)
        #expect(said(p) == "Um, one two. Three four.")
    }

    @Test func aSentenceTakesItsPausesAlong() {
        var p = project("One two. | Three | um, four. | Five six.")
        p.keep(sentence: p.sentence(around: id("four.", in: p)), false)
        #expect(said(p) == "One two. Five six.")
        p.putBack(.filler)
        #expect(said(p) == "One two. Five six.")
        p.putBack(.pause)
        // The silence in the middle of the sentence stays away. What is round it is the pause between its neighbors.
        let four = p.take.words.firstIndex { $0.text == "four." }!, three = p.take.words.firstIndex { $0.text == "Three" }!
        #expect(p.take.words[three...four].allSatisfy { !p.edits.keeps($0) })
    }

    @Test func dividingAsksNothingOfAnOlderProject() {
        // Sound(2 s) one Um two, from before there was a review.
        let parts: [(String, Double, Reason?, Kind)] = [("", 2, nil, .sound), ("one", 0.3, nil, .word), ("Um", 0.3, .filler, .word), ("two", 0.3, nil, .word)]
        var words: [Word] = [], at = 0.0
        for (text, length, auto, kind) in parts { words.append(Word(id: words.count, text: text, start: at, end: at + length, auto: auto, kind: kind)); at += length }
        var p = project(Take(words: words, duration: at))
        let old = p
        p.trim(to: .start, at: 1)
        p.noteCuts(since: old, by: .rule)
        #expect(!p.needsReview && near(p.plan.pieces[0].span.start, 1))
        // One that is still waiting goes on waiting.
        p = old
        p.review = SeenCuts()
        p.trim(to: .start, at: 1)
        p.noteCuts(since: old, by: .rule)
        #expect(p.take.words.filter { p.unreviewed.contains($0.id) }.map(\.text) == ["Um"])
    }

    @Test func textStaysInTheVideoAndApart() {
        var p = project(Take.silent(20))
        p.overlays = [Overlay(kind: .text, text: "Title", size: 0.09, start: 0), Overlay(kind: .text, text: "Second", size: 0.09, start: 4),
                      Overlay(kind: .text, text: "Last", size: 0.09, start: 16)]
        let height = p.overlays[0].y
        #expect(p.overlays.allSatisfy { $0.y == height })
        var before = p
        p.trim(to: .start, at: 8)
        p.setApart(since: before)
        let shown = p.overlays.map { p.shown($0, in: p.plan)! }
        #expect(shown[0].start == 0 && shown[1].start == 0 && near(shown[2].start, 8))
        #expect(p.overlays[0].y != p.overlays[1].y && p.overlays[2].y == height)
        // What stood after the new end stands before it now, for as long as it did.
        before = p
        p.trim(to: .end, at: 14)
        p.setApart(since: before)
        let last = p.shown(p.overlays[2], in: p.plan)!
        #expect(near(last.end, p.plan.length) && near(last.length, p.overlays[2].length))
    }
}

@Suite struct Sentences {
    @Test func aPauseToThinkDoesNotEndASentence() {
        var p = project("So today | I show you this. And then | we go home. |")
        let one = p.sentence(around: id("show", in: p))
        #expect(one.filter { $0.kind == .word }.map(\.text) == ["So", "today", "I", "show", "you", "this."])
        #expect(p.scenes.count > 2)
        #expect(p.plays(sentence: one))
        let before = p
        p.keep(sentence: one, false)
        #expect(said(p) == "And then we go home.")
        #expect(!p.plays(sentence: one))
        p.keep(sentence: one, true)
        #expect(said(p) == said(before))
        // The last one takes the pause after it, and the first has none before it.
        let last = p.sentence(around: id("home.", in: p))
        #expect(last.first?.text == "And" && last.last?.kind == .pause)
    }

    @Test func quotesAndFixedWordsEndOnesToo() {
        var p = project("He said “go home.” Then we left the house and")
        #expect(p.sentence(around: id("said", in: p)).map(\.text) == ["He", "said", "“go", "home.”"])
        #expect(p.sentence(around: id("left", in: p)).map(\.text) == ["Then", "we", "left", "the", "house", "and"])
        p.edits.fixed[id("left", in: p)] = "left."
        #expect(p.sentence(around: id("we", in: p)).map(\.text) == ["Then", "we", "left"])
    }

    @Test func withoutSentencesItIsTheLine() {
        let p = project("one two three | four five six")
        #expect(p.sentence(around: id("five", in: p)).map(\.text) == ["four", "five", "six"])
        // One that never seems to end is not worth the risk.
        let long = project("Hi. " + (0..<70).map { "w\($0)" }.joined(separator: " "))
        #expect(long.sentence(around: 40).count <= 60)
    }

    @Test func aNewClipBeginsANewOne() {
        var p = project("one two three")
        p.add(Clip(file: "b.mov", info: SourceInfo(duration: 0.9, width: 1080, height: 1920, fps: 1000)), say("four five six."))
        #expect(p.sentence(around: id("two", in: p)).filter { $0.kind == .word }.map(\.text) == ["one", "two", "three"])
        #expect(p.sentence(around: id("five", in: p)).filter { $0.kind == .word }.map(\.text) == ["four", "five", "six."])
    }

    @Test func lockedWordsAndFillers() {
        var p = project("Um, this one is mine. Next.")
        let one = p.sentence(around: id("one", in: p))
        p.edits.locked = [id("one", in: p)]
        p.keep(sentence: one, false)
        #expect(said(p) == "one Next.")
        #expect(!p.plays(sentence: one))
        p.keep(sentence: one, true)
        #expect(said(p) == "Um, this one is mine. Next.")
    }
}
