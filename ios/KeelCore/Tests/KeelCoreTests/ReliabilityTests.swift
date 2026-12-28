import AVFoundation
import Foundation
import Testing
@testable import KeelCore

private func shelf(_ body: (RecordingShelf, URL) async throws -> Void) async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(RecordingShelf(root: folder.appending(path: "Recordings")), folder)
}

@Test func aFilmedTakeOutlivesAFailedImport() async throws {
    try await shelf { shelf, folder in
        let filmed = folder.appending(path: "new.mov")
        try Data("take".utf8).write(to: filmed)
        var take = shelf.start()
        try take.add(filmed, brief: "say this")
        #expect(!FileManager.default.fileExists(atPath: filmed.path))
        // The import deletes what it was given, as it does when it fails or is stopped.
        try FileManager.default.removeItem(at: Recording.copy(take.urls[0]))
        let found = shelf.waiting()
        #expect(found.map(\.id) == [take.id] && found[0].files == take.files && found[0].brief == "say this")
        #expect(try Data(contentsOf: found[0].urls[0]) == Data("take".utf8))
        shelf.remove(take)
        #expect(shelf.waiting().isEmpty)
    }
}

@Test func partsAreFoundWithoutTheirList() async throws {
    try await shelf { shelf, folder in
        var take = shelf.start()
        for name in ["a", "b", "c"] {
            let url = folder.appending(path: "\(name).mov")
            try Data(name.utf8).write(to: url)
            try take.add(url, brief: "")
            try await Task.sleep(for: .milliseconds(20))
        }
        take.removeLast()
        #expect(shelf.waiting().first?.files == take.files && take.files.count == 2)
        try Data("broken".utf8).write(to: take.folder.appending(path: "recording.json"))
        #expect(shelf.waiting().first?.files == take.files)
    }
}

@Test func joinedPartsBecomeTheTake() async throws {
    try await shelf { shelf, folder in
        var take = shelf.start()
        for index in 0..<2 {
            let url = folder.appending(path: "\(index).mp4")
            try await film(url, red: 200, green: 40, blue: 40, seconds: 1)
            try take.add(url, brief: "")
        }
        await take.join(brief: "done")
        let found = try #require(shelf.waiting().first)
        #expect(take.files.count == 1 && found.files == take.files && found.brief == "done")
        #expect(abs(try await AVURLAsset(url: found.urls[0]).load(.duration).seconds - 2) < 0.1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: take.folder.path).count == 2)
    }
}

@Test func partsThatCannotBeJoinedStay() async throws {
    try await shelf { shelf, folder in
        var take = shelf.start()
        for index in 0..<2 {
            let url = folder.appending(path: "\(index).mov")
            try Data("not a film".utf8).write(to: url)
            try take.add(url, brief: "")
        }
        let before = take.files
        await take.join(brief: "")
        #expect(take.files == before && shelf.waiting().first?.files.count == 2)
    }
}

@Test func anExportNamesASoundItCannotFind() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var it = try await silentProject(folder)
    it.sounds = [Sound(kind: .music, title: "My song", file: "gone.m4a", volume: 0.2)]
    func build(strict: Bool) async throws -> CutVideo {
        try await CutVideo.build(it, plan: it.plan, folder: folder, painter: CaptionPainter(), finish: it.finish, sounds: it.sounds, shortSide: 240, strict: strict)
    }
    do { _ = try await build(strict: true); Issue.record("The export left the sound out") }
    catch { #expect((error as? MediaError)?.errorDescription?.contains("My song") == true) }
    #expect(try await build(strict: false).duration > 3.9)
    it.sounds = []
    var logo = Overlay(kind: .text, text: "", size: 0.1, start: 0)
    logo.file = "gone.png"
    it.overlays = [logo]
    await #expect(throws: MediaError.self) { try await build(strict: true) }
}

@Test func newWordsKeepWhatWasAddedMeanwhile() {
    var it = project("hello there")
    it.brief = "my brief"
    it.sounds = [Sound(kind: .music, title: "s", file: "s.m4a", volume: 0.2)]
    it.cover = Cover()
    it.edits.tightness = .tight
    #expect(!it.hasOwnCuts)
    it.edits.keep[0] = false
    #expect(it.hasOwnCuts)
    let before = it, read = say("completely new words here")
    let used = it.use([(clip: before.clips[0], take: read, heard: true)])
    #expect(used)
    #expect(it.take.words == read.words && it.hasTranscript && it.hearsFillers && !it.hasOwnCuts)
    #expect(it.edits.tightness == .tight && it.brief == before.brief && it.sounds == before.sounds && it.cover == before.cover && it.id == before.id && it.created == before.created)
    var other = before.clips[0]
    other.file = "another.mov"
    let now = it
    let mixed = it.use([(clip: before.clips[0], take: read, heard: true), (clip: other, take: read, heard: true)])
    #expect(!mixed && it == now)
}

@Test func aProjectStopsAtAnHour() {
    var it = project("hello there"), info = it.clips[0].info
    info.duration = Media.limit - it.clips[0].end
    #expect(it.hasRoom(for: info))
    info.duration += 1
    #expect(!it.hasRoom(for: info))
}

private func unread(_ lengths: [Double]) -> Project {
    func clip(_ index: Int) -> Clip { Clip(file: "\(index).mov", info: SourceInfo(duration: lengths[index], width: 1080, height: 1920, fps: 1000)) }
    var it = Project(title: "t", clip: clip(0), take: .silent(lengths[0]), hasTranscript: false, hearsFillers: false)
    it.deferredSpeech = true
    for index in lengths.indices.dropFirst() { it.add(clip(index), .silent(lengths[index]), heard: nil) }
    it.keepEverything()
    return it
}
private func same(_ a: CutPlan, _ b: CutPlan) -> Bool {
    a.pieces.count == b.pieces.count && zip(a.pieces, b.pieces).allSatisfy { $0.clip == $1.clip && near($0.span.start, $1.span.start) && near($0.span.end, $1.span.end) }
}

@Test func readingLaterCutsNothing() throws {
    let read = say("um the lid | the lid seals tight | | today")
    var it = unread([read.duration])
    #expect(it.plan.pieces.count == 1 && !it.hasOwnCuts)
    let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(it))
    #expect(saved.deferredSpeech == true)
    let before = it.plan
    let used = it.use([(clip: it.clips[0], take: read, heard: true)])
    #expect(used && it.deferredSpeech == nil && it.hasTranscript && same(it.plan, before))
    #expect(captionWords(it) == ["um", "the", "lid", "the", "lid", "seals", "tight", "today"])
}

@Test func readingLaterKeepsCutsMadeByEye() {
    let one = say("um the lid seals | | tight today for real | friends and more words"), two = say("another clip | with words")
    var it = unread([one.duration, two.duration])
    // Inside a word, inside a pause, and inside a word again.
    for at in [0.75, 1.9, 4.0] { it.divide(at: at) }
    it.keep(it.scenes[1], false)
    it.moveScenes(IndexSet(integer: 3), to: 0)
    it.trim(it.scenes[1].id, start: 0.2, end: 0.1)
    let locked = it.scenes[3].first
    it.edits.locked.insert(locked)
    let before = it.plan, clips = it.clips
    let used = it.use([(clip: clips[0], take: one, heard: true), (clip: clips[1], take: two, heard: true)])
    #expect(used && it.deferredSpeech == nil)
    #expect(same(it.plan, before), "\(before.pieces) \(it.plan.pieces)")
    #expect(!it.edits.locked.isEmpty && Set(it.take.words.map(\.id)).count == it.take.words.count)
}

@Test func readingLaterKeepsAnyCut() {
    var random = SystemRandomNumberGenerator()
    let one = say("um the lid seals | tight today | | for real friends | and so many more words | here um now")
    for _ in 0..<200 {
        var it = unread([one.duration])
        var edges: [Double] = []
        for _ in 0..<4 {
            let at = Double.random(in: 0.2...(one.duration - 0.2), using: &random)
            // An edge a hair from a word's own edge moves to it, less than a frame away.
            guard one.words.allSatisfy({ abs($0.start - at) > 0.021 && abs($0.end - at) > 0.021 }) else { continue }
            if it.canDivide(at: at) { it.divide(at: at); edges.append(at) }
        }
        let scenes = it.scenes
        if scenes.count > 2 { it.keep(scenes[Int.random(in: 0..<scenes.count, using: &random)], false); it.moveScenes(IndexSet(integer: 0), to: scenes.count) }
        let before = it.plan
        _ = it.use([(clip: it.clips[0], take: one, heard: true)])
        #expect(same(it.plan, before), "\(edges) \(before.pieces) \(it.plan.pieces)")
    }
}

@Test func onlyCopiesFromEarlierLaunchesAreCleared() throws {
    let folder = try workspace(), files = FileManager.default
    defer { try? files.removeItem(at: folder) }
    func make(_ name: String) throws -> URL {
        let url = folder.appending(path: name)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }
    let copies = try [make("\(UUID().uuidString).jpg"), make("\(UUID().uuidString).mp4"), make("\(UUID().uuidString)/preview.mp4")]
    let others = try [make("whoosh.wav"), make("TemporaryItems/a"), make("Exports/LineCut video.mp4"), Leftovers.newFilm(in: folder)]
    try Data("film".utf8).write(to: others[3])
    let leftovers = Leftovers(in: folder)
    // A photo picked after opening LineCut keeps its own, older date.
    let picked = try make("\(UUID().uuidString).jpg")
    try files.setAttributes([.modificationDate: Date.distantPast, .creationDate: Date.distantPast], ofItemAtPath: picked.path)
    leftovers.removeCopies()
    #expect(copies.allSatisfy { !files.fileExists(atPath: $0.path) })
    #expect((others + [picked]).allSatisfy { files.fileExists(atPath: $0.path) })
}
