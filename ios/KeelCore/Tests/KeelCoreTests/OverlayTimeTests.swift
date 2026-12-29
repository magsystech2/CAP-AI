import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import KeelCore

/// A quiet ten-second video with one text of its own time.
private func titled(at start: Double = 4) -> (Project, UUID) {
    var p = project(Take.silent(10))
    p.keepEverything()
    let title = Overlay(kind: .text, text: "Hello", size: 0.09, start: start)
    p.overlays = [title]
    return (p, title.id)
}

private func span(_ p: Project) -> Span? { p.shown(p.overlays[0], in: p.plan) }

@Test func textForTheWholeVideoStaysWholeWhateverHappensToTheCut() throws {
    var (p, id) = titled()
    p.time(id, whole: true)
    #expect(span(p) == Span(0, p.plan.length))
    // Shorter, faster and saved: still from the first picture to the last.
    p.divide(at: 6)
    p.keep(p.scenes[1], false)
    p.finish.speed = 1.5
    #expect(p.plan.length < 5 && span(p) == Span(0, p.plan.length))
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)) == p)
}

@Test func afterTheWholeVideoTextGetsItsOwnTimeBack() {
    var (p, id) = titled()
    let before = p
    p.time(id, whole: true)
    p.time(id, whole: false)
    #expect(p == before)
    #expect(near(span(p)!.start, 4) && near(span(p)!.end, 7))
}

@Test func textStartsAndEndsAtThePlayhead() {
    var (p, id) = titled()
    p.time(id, start: 2)
    #expect(near(span(p)!.start, 2) && near(span(p)!.end, 5))
    p.time(id, end: 9)
    #expect(near(span(p)!.start, 2) && near(span(p)!.end, 9))
    // Never shorter than can be read, wherever the playhead is.
    p.time(id, end: 1)
    #expect(near(span(p)!.length, 0.5))
    p.time(id, length: 0)
    #expect(near(span(p)!.length, 0.5))
}

@Test func whatStaysToTheEndIsInTheVeryLastPicture() {
    let frame = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 360, height: 640))
    func seen(_ p: Project, at time: Double) -> Bool {
        CaptionPainter(p, plan: p.plan, folder: .temporaryDirectory).paint(frame, at: time, size: frame.extent.size) !== frame
    }
    // Added with the playhead at the end, where the video stopped playing: the last seconds are its own, and it shows while it's typed.
    var (p, id) = titled(at: 7)
    #expect(near(p.plan.length, 10) && seen(p, at: 10) && seen(p, at: 10.03) && !seen(p, at: 6.9))
    p.time(id, whole: true)
    #expect(seen(p, at: 0) && seen(p, at: 10))
    // One that is over before the end stays away.
    let (early, _) = titled(at: 4)
    #expect(seen(early, at: 5) && !seen(early, at: 7.1) && !seen(early, at: 10))
}

@Test func aHairAfterTheBeginningIsTheBeginning() {
    var (p, id) = titled()
    p.time(id, start: 0.04)
    #expect(span(p)!.start == 0)
    p.time(id, start: 0.5)
    #expect(near(span(p)!.start, 0.5))
}

@Test func changingTheLengthOfATemplatesWordsLeavesThemWhereTheyAre() throws {
    let texts = Template.bigWords.lines.map(\.text)
    let media = Template.bigWords.slots(texts).indices.map { Template.Media(file: "\($0).mp4", info: SourceInfo(duration: 4, width: 1080, height: 1440, fps: 30)) }
    var p = try #require(Template.bigWords.make(texts, media: media, sound: true))
    let second = p.overlays[1], before = try #require(p.shown(second, in: p.plan))
    #expect(second.hold == .clip && before.start > 0)
    p.time(second.id, length: before.length + 0.5)
    let after = try #require(p.shown(p.overlays[1], in: p.plan))
    #expect(p.overlays[1].hold == nil && abs(after.start - before.start) < 0.01 && abs(after.length - before.length - 0.5) < 0.01)
    // Whole and back again leaves them with the time they had.
    var again = try #require(Template.bigWords.make(texts, media: media, sound: true))
    let same = again.overlays[1], had = try #require(again.shown(same, in: again.plan))
    again.time(same.id, whole: true)
    again.time(same.id, whole: false)
    let has = try #require(again.shown(again.overlays[1], in: again.plan))
    #expect(abs(has.start - had.start) < 0.01 && abs(has.length - had.length) < 0.01)
}

@Test func aTapFindsTheWordsItMet() throws {
    for size in [CGSize(width: 202.5, height: 360), CGSize(width: 640, height: 360)] {
        var title = Overlay(kind: .text, text: "Hello there", size: 0.09, start: 0)
        (title.x, title.y) = (0.4, 0.25)
        let box = try #require(CaptionPainter.frame(of: title, in: size, folder: .temporaryDirectory))
        #expect(abs(box.midX - 0.4 * size.width) < 3 && abs(box.midY - 0.25 * size.height) < 6)
        #expect(box.width > 40 && box.width < size.width && box.height < 0.25 * size.height)
    }
    #expect(CaptionPainter.frame(of: Overlay(kind: .photo, file: "gone.png", size: 0.3, start: 0), in: CGSize(width: 200, height: 360), folder: .temporaryDirectory) == nil)
}

@Test func aNewTimeMovesTextClearOfWordsItDidNotMeetBefore() {
    var (p, id) = titled(at: 0)
    func timed(_ p: Project, _ id: UUID, start: Double? = nil, length: Double? = nil, whole: Bool? = nil) -> Project {
        var next = p
        next.time(id, start: start, length: length, whole: whole)
        next.setApart(since: p)
        return next
    }
    let later = Overlay(kind: .text, text: "Later", size: 0.09, start: 6)
    p.overlays.append(later)
    let place = later.y
    // They never show together, so both stand in the same place.
    p = timed(p, id, length: 2)
    #expect(p.overlays.map(\.y) == [place, place])
    // For the whole video, or starting earlier, it meets the other one and goes below it. The other one stays.
    let whole = timed(p, later.id, whole: true), early = timed(p, later.id, start: 1)
    #expect(whole.overlays[0].y == place && whole.overlays[1].y > place + 0.04)
    #expect(early.overlays[1].y == whole.overlays[1].y)
    // Someone put these two on top of each other: they stay there.
    p.time(later.id, start: 1)
    let chosen = p
    p = timed(p, later.id, whole: true)
    #expect(p.overlays.map(\.y) == chosen.overlays.map(\.y))
}
