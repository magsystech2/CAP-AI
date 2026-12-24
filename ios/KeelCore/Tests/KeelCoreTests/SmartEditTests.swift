import Foundation
import Testing
@testable import KeelCore

@Test func followUpsReplaceConflictingChoices() {
    let actions = StudioAction.refine([.captions, .loose, .square], with: [.noCaptions, .tight, .tall])
    #expect(actions == [.noCaptions, .tight, .tall])
    #expect(StudioAction.refine(actions, with: [.review, .duck]) == [.review, .duck])
}

@Test func trackingInterpolatesAndClampsToSamples() throws {
    let points = [FocusPoint(time: 1, x: 0.2, y: 0.3), FocusPoint(time: 3, x: 0.8, y: 0.7)]
    #expect(FocusPoint.position([], at: 0) == nil)
    #expect(FocusPoint.position(points, at: 0)?.x == 0.2)
    #expect(FocusPoint.position(points, at: 4)?.x == 0.8)
    let center = try #require(FocusPoint.position(points, at: 2))
    #expect(abs(center.x - 0.5) < 0.001)
    #expect(abs(center.y - 0.5) < 0.001)
}

@Test func tempoRequiresRegularOnsets() throws {
    #expect(PulseEstimate.detect(Array(repeating: 0.0, count: 1000)) == nil)
    let envelope = (0..<1000).map { $0 % 50 == 10 ? 1.0 : 0.0 }
    let estimate = try #require(PulseEstimate.detect(envelope))
    #expect(estimate.bpm == 120)
    #expect(estimate.offset == 0.1)
}

@Test func effectsOnlyTouchSelectedEdges() {
    let effect = CutEffect.black
    #expect(effect.amount(elapsed: 0, length: 2, incoming: false, outgoing: true, duration: 1) == 0)
    #expect(effect.amount(elapsed: 2, length: 2, incoming: false, outgoing: true, duration: 1) == 1)
    #expect(effect.amount(elapsed: 0.1, length: 0.2, incoming: true, outgoing: true, duration: 1) == 0)
    #expect(CutEffect.none.amount(elapsed: 0, length: 2, incoming: true, outgoing: true, duration: 1) == 0)
}

@Test func legacyProjectsLeaveTrackingAndTransitionsOff() throws {
    var p = project(.silent(4))
    let initial = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
    #expect(initial.finish.cutEffect == nil)
    #expect(initial.finish.followFace == nil)
    #expect(initial.clips[0].focusPath == nil)
    p.finish.cutEffect = .zoom
    p.finish.effectDuration = 0.35
    p.finish.gapLevel = 0.1
    p.finish.followFace = true
    p.clips[0].focusPath = [FocusPoint(time: 0, x: 0.35, y: 0.5)]
    let result = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
    #expect(result == p)
    #expect(result.plan == initial.plan)
}
