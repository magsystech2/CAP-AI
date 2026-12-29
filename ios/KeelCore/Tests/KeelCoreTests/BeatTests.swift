import Foundation
import Testing
@testable import KeelCore

/// The beats of LineCut's own tunes.
private let tunes = [Beat(69, bar: 3)] + [72, 78, 84, 88, 90, 100, 104, 112, 122, 126].map { Beat($0) }
private let flight = 17.0 / 30

/// When each flight is over, and the end.
private func landings(_ lengths: [Double]) -> [Double] {
    var at = 0.0
    return lengths.map { at += $0; return at }.enumerated().map { $0.offset + 1 < lengths.count ? $0.element + flight : $0.element }
}
/// How far that is from the nearest beat, or from the nearest first beat of a bar.
private func off(_ time: Double, _ beat: Beat, bars: Bool = false) -> Double {
    let step = beat.length * (bars ? Double(beat.bar) : 1)
    return abs(time - (time / step).rounded() * step)
}
private func moments(_ infos: [SourceInfo], _ beat: Beat?, texts: [String] = ["GOOD TIMES", ""]) throws -> Project {
    try #require(Template.moments.make(texts, media: Template.moments.pictures(texts).map { Template.Media(file: "\($0 % infos.count).mp4", info: infos[$0 % infos.count]) }, sound: false, beat: beat))
}
private func lengths(_ project: Project) -> [Double] { project.plan.pieces.map(\.span.length) }
private let photo = SourceInfo(duration: 5, width: 1080, height: 1920, fps: 30)

@Test(arguments: tunes) func everyFlightEndsWithABar(_ beat: Beat) throws {
    for texts in [["GOOD TIMES", ""], ["", ""], ["Our first summer up in the mountains", "See you all again next year"]] {
        let stays = Template.moments.slots(texts, beat: beat).map(\.length), ends = landings(stays), bar = beat.length * Double(beat.bar)
        #expect(stays.count == 6 && ends.allSatisfy { off($0, beat, bars: true) < 0.017 }, "\(ends)")
        // Every cut is on a frame, and nobody has to hurry to read.
        #expect(stays.allSatisfy { abs($0 * 30 - ($0 * 30).rounded()) < 1e-6 && $0 > 1.3 })
        #expect(texts[0].isEmpty || stays[0] >= (texts[0].count > 20 ? 2.1 : 1.65), "\(stays[0])")
        #expect(abs(stays[1] - bar) < 0.04 && ends[5] > 11 && ends[5] < (texts[0].count > 20 ? 27 : 20.1), "\(ends[5])")
        #expect(Template.moments.filmLength(texts, beat: beat) >= stays.max()! + 0.5)
    }
}

/// Phones film at other rates, and some clips are short. None of that adds up to a flight beside the beat.
@Test(arguments: tunes) func clipsKeepToTheBeatToo(_ beat: Beat) throws {
    for fps in [23.976, 24, 25, 29.97, 30.02, 59.94, 60] {
        let clip = SourceInfo(duration: 20, width: 1080, height: 1920, fps: fps), made = try moments([clip], beat)
        #expect(landings(lengths(made)).allSatisfy { off($0, beat, bars: true) < 0.5 / fps + 0.018 }, "\(fps)")
    }
    let short = SourceInfo(duration: 1.7, width: 1080, height: 1920, fps: 29.97), mixed = try moments([photo, short, photo, photo, photo, photo], beat), ends = landings(lengths(mixed))
    #expect(ends.allSatisfy { off($0, beat) < 0.035 }, "\(ends)")
    // Only the short one leaves early. The photo after it is back in time.
    #expect(off(ends[2], beat, bars: true) < 0.035 && off(ends[3], beat, bars: true) < 0.035 && off(ends[5], beat, bars: true) < 0.035, "\(ends)")
    #expect(lengths(mixed).allSatisfy { $0 > 0.8 && $0 < 1.6 * max(2.4, beat.length * Double(beat.bar)) }, "\(lengths(mixed))")
    // One of less than a beat can't be saved, but the ones after it can.
    let tiny = try moments([photo, SourceInfo(duration: 0.4, width: 1080, height: 1920, fps: 30), photo, photo, photo, photo], beat), rest = landings(lengths(tiny))
    #expect(off(rest[0], beat, bars: true) < 0.017 && rest[2...].allSatisfy { off($0, beat, bars: true) < 0.035 }, "\(rest)")
}

@Test func onlyThreeDMomentsAsksForABeat() {
    for template in Template.allCases where template != .moments {
        let texts = template.lines.map(\.text)
        #expect(template.slots(texts, beat: Beat(100)) == template.slots(texts))
    }
    #expect(Template.moments.slots([]).map(\.length) == [2.6, 2.2, 2.2, 2.2, 2.2, 2.8])
}

/// Another tune in the editor leaves everything as if the video had been made with that one, and none as if it had been made without.
@Test func threeDMomentsFollowsItsTune() throws {
    for start in [nil, Beat(100), Beat(126), Beat(69, bar: 3)] as [Beat?] {
        var project = try moments([photo], start), title = "GOOD TIMES"
        for beat in tunes + [nil] {
            project.land(on: beat)
            let made = try moments([photo], beat, texts: [title, ""])
            #expect(project.keepsBeat && project.take == made.take && project.edits == made.edits && lengths(project) == lengths(made))
            if let beat { #expect(landings(lengths(project)).allSatisfy { off($0, beat, bars: true) < 0.018 }, "\(beat): \(landings(lengths(project)))") }
            // At the very start there is nothing to cut off, and the title is up with its photo.
            let at = project.plan.source(at: 0)
            #expect(!project.canTrim(to: .start, at: at) && !project.canTrim(to: .end, at: at) && !project.canDivide(at: at))
            #expect(project.shown(project.overlays[0], in: project.plan)?.start == 0)
            // Saved, opened again, and with other words, it still follows.
            project = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
            title = beat?.bar == 3 ? "Our first summer up in the mountains" : "GOOD TIMES"
            project.overlays[0].text = title
        }
    }
    // Clips that are too short for some tunes come back when there is time for them.
    let clips = [photo, SourceInfo(duration: 1.7, width: 1080, height: 1920, fps: 29.97), SourceInfo(duration: 0.4, width: 1080, height: 1920, fps: 60), SourceInfo(duration: 20, width: 1080, height: 1920, fps: 59.94), photo, photo]
    var project = try moments(clips, nil)
    #expect(zip(lengths(project), [2.6, 1.63, 0.33, 2.2, 2.2, 2.8]).allSatisfy { abs($0 - $1) < 0.02 }, "\(lengths(project))")
    for beat in tunes + [nil] {
        project.land(on: beat)
        let made = try moments(clips, beat)
        #expect(project.keepsBeat && project.edits == made.edits)
        // Added up in another order, the same time can differ by a rounding error.
        #expect(zip(project.take.words, made.take.words).allSatisfy { $0.id == $1.id && abs($0.start - $1.start) < 1e-9 && abs($0.end - $1.end) < 1e-9 })
    }
}

/// What someone changed by hand stays.
@Test func photosCutByHandStayAsTheyAre() throws {
    let made = try moments([photo], Beat(100))
    func stays(_ edit: (inout Project) -> Void) -> Bool {
        var edited = made
        edit(&edited)
        let before = edited
        edited.land(on: Beat(126))
        #expect(edited.keepsBeat == (edited != before))
        return edited == before
    }
    #expect(!stays { _ in })
    #expect(stays { $0.trim($0.scenes[2].id, end: 0.3) } && stays { $0.moveScenes(IndexSet(integer: 1), to: 4) } && stays { $0.keep($0.scenes[3], false) })
    #expect(stays { $0.trim(to: .start, at: $0.plan.source(at: 1)) } && stays { $0.trim(to: .end, at: $0.plan.source(at: 9)) })
    #expect(stays { $0.divide(at: $0.plan.source(at: 6)) } && stays { $0.finish.speed = 1.5 } && stays { $0.template = .recap })
}
