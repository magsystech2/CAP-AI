import Foundation
import Testing
@testable import KeelCore

@Test func deferredImportsStayWholeAfterReadingWords() throws {
    let transcript = say("hello | um there")
    var original = project(Take.silent(transcript.duration))
    original.deferredSpeech = true
    original.hasTranscript = false
    original.keepEverything()
    let data = try JSONEncoder().encode(original)
    var decoded = try JSONDecoder().decode(Project.self, from: data)
    #expect(decoded.deferredSpeech == true)
    #expect(!decoded.hasOwnCuts)
    let clip = decoded.clips[0]
    let accepted = decoded.use([(clip: clip, take: transcript, heard: true)])
    #expect(accepted)
    #expect(decoded.hasTranscript && decoded.deferredSpeech == nil)
    #expect(near(decoded.plan.length, original.plan.length))
    #expect(decoded.take.kept(decoded.edits).allSatisfy { $0 })
}

@Test func aManualSplitRequiresConsentBeforeTranscription() {
    var p = project(Take.silent(10))
    p.deferredSpeech = true
    p.keepEverything()
    p.divide(at: 3)
    #expect(p.hasOwnCuts)
    #expect(near(p.plan.length, 10))
}

@Test func oldProjectsDoNotDeferSpeech() throws {
    let saved = try JSONEncoder().encode(project("one two"))
    let loaded = try JSONDecoder().decode(Project.self, from: saved)
    #expect(loaded.deferredSpeech == nil && loaded.hasTranscript)
}

@Test func alternativesRespectUserChoices() {
    var p = project("one two | three four")
    p.edits.locked.insert(0)
    p.edits.keep[1] = false
    p.look.style = .off
    let original = p
    for option in CutVersion.allCases {
        let cut = option.make(from: p)
        #expect(cut.look.style == CaptionLook.Style.off)
        #expect(cut.edits.keep == p.edits.keep && cut.edits.locked == p.edits.locked)
        #expect(cut.clips == p.clips)
    }
    #expect(CutVersion.quick.make(from: p).plan.length <= CutVersion.natural.make(from: p).plan.length)
    #expect(p == original)
}

@Test func followUpsKeepUnrelatedRequests() {
    let next = StudioAction.refining([.square, .tight, .captions], with: [.animated, .loose, .reel])
    #expect(next == [.reel, .square, .animated, .loose])
    var video = project("hello world")
    for request in next { request.apply(to: &video) }
    #expect(video.finish.shape == Finish.Shape.square)
    #expect(video.look.motion == Motion.pop)
    #expect(video.edits.tightness == Tightness.loose)
    #expect(StudioAction.refining(next, with: [.noCaptions]).last == StudioAction.noCaptions)
}

@Test func arrangementReservesLongClipsForLongPlaces() {
    let order = Template.bigWords.arrangement(["a b"], candidates: [(2, 0.56), (0.9, 0.56)])
    #expect(order == [1, 0])
    let one = Template.quote.arrangement([], candidates: [(nil, 1.9), (nil, 0.56), (0.1, 0.56)])
    #expect(one == [1, 0, 2])
}

@Test func everyTemplateKeepsEveryCandidate() {
    for template in Template.allCases {
        let texts = template.lines.map(\.text)
        for count in [0, 1, 2, 12] {
            let items: [(Double?, Double)] = (0..<count).map { (Double($0 + 1), 1.0) }
            let order = template.arrangement(texts, candidates: items)
            #expect(order.sorted() == Array(items.indices))
        }
    }
}
