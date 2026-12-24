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

@Test func exportsUseIndependentMovieFiles() {
    let first = ProjectStore.exportURL()
    #expect(first != ProjectStore.exportURL())
    #expect(first.pathExtension == "mp4")
}
