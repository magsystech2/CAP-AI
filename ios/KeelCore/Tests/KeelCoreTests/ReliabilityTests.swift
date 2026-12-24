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
