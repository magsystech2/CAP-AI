import Foundation
import Testing
@testable import KeelCore

private func withStore(_ body: (ProjectStore, Project, URL) throws -> Void) throws {
    let original = project("hello there")
    let folder = FileManager.default.temporaryDirectory.appending(path: original.id.uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(ProjectStore(folder: folder), original, folder.appending(path: "project.json"))
}

@Test func legacyManifestGetsRecoveryCopyOnFirstEdit() throws {
    try withStore { store, original, url in
        try JSONEncoder().encode(original).write(to: url)
        var changed = original
        changed.title = "Edited"
        try store.save(changed)
        let latest = try store.load()
        #expect(latest.project == changed)
        #expect(!latest.recovered)
        try Data("broken".utf8).write(to: url)
        let restored = try store.load()
        #expect(restored.recovered)
        #expect(restored.project == original)
        try store.save(changed)
        try FileManager.default.removeItem(at: url)
        let fallback = try store.load()
        #expect(fallback.project == original)
    }
}

@Test func firstSaveSurvivesMissingPrimary() throws {
    try withStore { store, original, url in
        try store.save(original)
        try FileManager.default.removeItem(at: url)
        let loaded = try store.load()
        #expect(loaded.recovered)
        #expect(loaded.project == original)
    }
}

@Test func foreignManifestIsRejected() throws {
    try withStore { store, _, url in
        let foreign = project("a different project")
        try JSONEncoder().encode(foreign).write(to: url)
        #expect(throws: (any Error).self) { try store.load() }
        #expect(throws: (any Error).self) { try store.save(foreign) }
    }
}

@Test func failedBackupLeavesPrimaryIntact() throws {
    try withStore { store, original, url in
        try JSONEncoder().encode(original).write(to: url)
        let backup = url.deletingLastPathComponent().appending(path: "project.previous.json")
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: false)
        var changed = original
        changed.title = "Unsaved"
        #expect(throws: (any Error).self) { try store.save(changed) }
        let loaded = try store.load()
        #expect(loaded.project == original)
    }
}

@Test func exportsUseIndependentMovieFiles() throws {
    let first = try ProjectStore.exportURL(), second = try ProjectStore.exportURL()
    #expect(first != second)
    // The name people see when they share it stays readable.
    #expect(first.lastPathComponent == "LineCut video.mp4" && second.lastPathComponent == "LineCut video.mp4")
    try Data("a".utf8).write(to: first)
    try Data("b".utf8).write(to: second)
    ProjectStore.removeExport(first)
    #expect(!FileManager.default.fileExists(atPath: first.path) && FileManager.default.fileExists(atPath: second.path))
    ProjectStore.removeExport(second)
}

@Test func repairKeepsTheDamagedFileAndRecoversOnce() throws {
    try withStore { store, original, url in
        try store.save(original)
        try Data("broken".utf8).write(to: url)
        let restored = try store.load()
        #expect(restored.recovered)
        try store.repair(with: restored.project)
        let next = try ProjectStore(folder: store.folder).load()
        #expect(!next.recovered && next.project == original)
        let aside = store.folder.appending(path: "project.damaged.json")
        #expect(try Data(contentsOf: aside) == Data("broken".utf8))
        #expect(ProjectStore.manifests.contains(aside.lastPathComponent))
    }
}

@Test func everySaveKeepsTheOneBefore() throws {
    try withStore { store, original, url in
        var edited = original
        for title in ["One", "Two", "Three"] { edited.title = title; try store.save(edited) }
        try Data("broken".utf8).write(to: url)
        #expect(try ProjectStore(folder: store.folder).load().project.title == "Two")
    }
}

@Test func onlyAFolderWithNothingToLoseIsEmpty() throws {
    try withStore { store, original, url in
        #expect(store.isEmpty)
        try Data().write(to: store.folder.appending(path: "poster.jpg"))
        #expect(store.isEmpty)
        try Data().write(to: store.folder.appending(path: "clip-1.mov"))
        #expect(!store.isEmpty)
        try store.delete()
        try store.delete() // already gone, still fine
        #expect(!FileManager.default.fileExists(atPath: store.folder.path))
    }
}

@Test func aVersionOneProjectOpensAndGetsABackup() throws {
    try withStore { store, original, url in
        let old = """
        {"id":"\(original.id.uuidString)","title":"Take","created":0,"file":"source.mov","info":{"duration":1,"width":1080,"height":1920,"fps":30},
         "take":{"duration":1,"words":[{"id":0,"text":"hi","start":0,"end":1,"kind":"word"}]},"hasTranscript":true,"hearsFillers":true}
        """
        try Data(old.utf8).write(to: url)
        var it = try store.load().project
        #expect(it.clips.first?.file == "source.mov")
        it.title = "Edited"
        try store.save(it)
        try FileManager.default.removeItem(at: url)
        #expect(try store.load().project.title == "Take")
    }
}
