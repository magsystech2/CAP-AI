import Foundation
import Testing
@testable import KeelCore

private func blank() -> Project {
    Project(title: "Test", clip: Clip(file: "a.mov", info: SourceInfo(duration: 4, width: 1080, height: 1920, fps: 30)), take: .silent(4), hasTranscript: false, hearsFillers: false)
}

@Test func theUsualStyleCarriesCaptionsAndPausesOnly() throws {
    var done = blank()
    #expect(UsualStyle(done).isStandard)
    done.look.style = .pop; done.look.size = .large; done.edits.tightness = .tight; done.finish.shape = .square; done.finish.speed = 1.5
    let usual = try JSONDecoder().decode(UsualStyle.self, from: JSONEncoder().encode(UsualStyle(done)))
    var next = blank(); usual.apply(to: &next)
    #expect(usual.isUsed(by: next) && !usual.isStandard && next.look == done.look && next.edits.tightness == .tight)
    #expect(next.finish == Finish() && !next.hasOwnCuts)
    UsualStyle.clear(&next)
    #expect(next == { var plain = blank(); (plain.id, plain.created) = (next.id, next.created); return plain }())
}

@Test func suggestsWordsThatAreClose() {
    let said = ["We", "left", "the", "city", "before", "sunrise.", "By", "the", "Lake,", "mountains", "lake"]
    #expect(Nearest.words(to: "sunrize", in: said) == ["sunrise"])
    #expect(Nearest.words(to: "lakes", in: said) == ["lake"])
    #expect(Nearest.words(to: "mountain bike", in: said) == ["mountains"])
    #expect(Nearest.words(to: "elephant", in: said).isEmpty && Nearest.words(to: "", in: said).isEmpty)
    #expect(Nearest.words(to: "captoins", in: ["Captions", "Cover", "Music"]) == ["captions"])
}
