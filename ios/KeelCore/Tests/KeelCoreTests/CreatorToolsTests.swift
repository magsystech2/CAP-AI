@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import KeelCore

@Test func oldCutsDefaultToNoVideoLayersOrCaptionMotion() throws {
    let original = project("a short explanation")
    let data = try JSONEncoder().encode(original)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    json.removeValue(forKey: "videoLayers")
    var look = try #require(json["look"] as? [String: Any])
    look.removeValue(forKey: "motion")
    json["look"] = look
    let restored = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(restored.videoLayers.isEmpty)
    #expect(restored.look.motion == .none)
    #expect(restored.plan == original.plan)
}

@Test func insetPlacementAndAnimatedCaptionsRoundTrip() throws {
    var p = project(.silent(5))
    p.videoLayers = [InsetVideo(file: "broll-x.mov", start: 1, length: 3)]
    p.videoLayers[0].x = 0.3
    p.look.motion = .rise
    let copy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
    #expect(copy == p)
}

@Test func reviewFindsMissingLayersAndUnsafeTitle() throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var p = project(.silent(4))
    p.videoLayers = [InsetVideo(file: "missing.mov", start: 10, length: 1)]
    var title = TitleCard.hook.make("Watch", at: 0, face: .clean)
    title.x = 0.01
    p.overlays = [title]
    let report = CutReview(p, folder: folder)
    #expect(report.missing.contains("missing.mov"))
    #expect(report.warnings.contains { $0.contains("edge") })
    #expect(report.warnings.contains { $0.contains("layer") })
}

@Test func musicWarningNeedsSomethingToCover() throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var p = project(.silent(4))
    p.sounds = [Sound(kind: .music, title: "A", file: "a", volume: 1)]
    func warns() -> Bool { CutReview(p, folder: folder).warnings.contains { $0.contains("speech") } }
    #expect(warns())
    p.template = .photoWords
    p.mutesClips = true
    #expect(!warns())
    p.sounds.append(Sound(kind: .voice, title: "B", file: "b", volume: 1))
    #expect(warns())
}

@Test func speechBalancePreservesVoiceAndQuietMusic() {
    var p = project("voice test")
    p.sounds = [Sound(kind: .voice, title: "A", file: "a", volume: 0.8),
                Sound(kind: .music, title: "B", file: "b", volume: 0.7),
                Sound(kind: .music, title: "C", file: "c", volume: 0.1)]
    p.balanceSpeech()
    #expect(p.sounds.map(\.volume) == [0.8, 0.28, 0.1])
    #expect(p.finish.duckMusic == true)
    #expect(p.finish.quietPauses == true)
}

@Test func gridLeavesSpeechAlone() {
    var p = project(.silent(6))
    p.videoLayers = [InsetVideo(file: "test", start: 1.44, length: 1)]
    let plan = p.plan
    p.alignGraphics(bpm: 120, offset: 0)
    #expect(p.videoLayers[0].start == 1.5)
    #expect(p.plan == plan)
}

@Test func applyingBrandTwiceKeepsOneHandleAndOriginalMedia() throws {
    var p = project("hello there")
    let clips = p.clips
    var other = project("different footage")
    other.look.motion = .pop
    let preset = BrandPreset(name: "Talk", project: other, handle: "@talk")
    let saved = try JSONDecoder().decode(BrandPreset.self, from: JSONEncoder().encode(preset))
    saved.apply(to: &p)
    saved.apply(to: &p)
    #expect(p.overlays.count == 1)
    #expect(p.clips == clips)
    #expect(p.look.motion == .pop)
}

@Test func storyDraftRespectsLockedWords() throws {
    var p = project("one two three")
    let ideas = p.storyIdeas(seconds: 30)
    let first = try #require(ideas.first?.words.first)
    p.edits.locked.insert(first.id)
    #expect(p.storyIdeas(seconds: 30).allSatisfy { $0.words.contains(first) })
    #expect(project(.silent(5)).storyIdeas(seconds: 30).isEmpty)
}

@Test func overlappingLayersRenderInOrderAndEndOnTime() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var p = try await silentProject(folder)
    try await film(folder.appending(path: "red.mp4"), red: 200, green: 30, blue: 35, seconds: 3)
    try await film(folder.appending(path: "blue.mp4"), red: 20, green: 30, blue: 200, seconds: 1)
    var red = InsetVideo(file: "red.mp4", start: 0, length: 3)
    red.x = 0.5
    red.y = 0.5
    var blue = InsetVideo(file: "blue.mp4", start: 1, length: 1)
    blue.x = 0.5
    blue.y = 0.5
    p.videoLayers = [red, blue]
    let cut = try await CutVideo.build(p, plan: p.plan, folder: folder, painter: CaptionPainter(), finish: p.finish, shortSide: 240)
    let out = folder.appending(path: "result.mp4")
    try await cut.export(to: out) { _ in }
    let movie = AVURLAsset(url: out)
    for (time, channel) in [(0.5, 0), (1.5, 2), (2.5, 0), (3.5, 1)] {
        let pixel = try await color(movie, at: time)
        #expect(pixel[channel] > 120)
    }
    await #expect(throws: MediaError.self) { try await Media.verifyMovie(out, expected: 9) }
}

@Test func openingTitleLeavesRoomForTheHandle() throws {
    var p = project("hello there")
    BrandPreset(name: "Talk", project: p, handle: "@talk").apply(to: &p)
    let handle = try #require(p.overlays.first)
    let title = TitleCard.hook.make("Three quick tips", at: 0, face: .clean)
    // Text boxes are about twice as tall as their letters, measured on the short side. Wide video is the tightest.
    #expect(title.y - handle.y >= title.size + handle.size)
}
