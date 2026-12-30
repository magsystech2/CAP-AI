import Foundation

/// A project folder owns both revisions. Never load a copied manifest under the original ID.
public final class ProjectStore {
    /// Files that belong to one project only, so a duplicate must not carry them over.
    public static let manifests: Set = ["project.json", "project.previous.json", "project.damaged.json"]

    public let folder: URL
    private var primary: URL { folder.appending(path: "project.json") }
    private var backup: URL { folder.appending(path: "project.previous.json") }
    private var damaged: URL { folder.appending(path: "project.damaged.json") }
    /// The last revision known to be readable. Keeping it saves decoding the file again on every step of a slider.
    private var good: Data?

    public init(folder: URL) { self.folder = folder }

    private func decode(_ data: Data) throws -> Project {
        let project = try JSONDecoder().decode(Project.self, from: data)
        guard project.id == UUID(uuidString: folder.lastPathComponent), !project.clips.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return project
    }

    public func load() throws -> (project: Project, recovered: Bool) {
        func read(_ url: URL) throws -> Project {
            let data = try Data(contentsOf: url), project = try decode(data)
            good = data
            return project
        }
        do { return (try read(primary), false) }
        catch { return (try read(backup), true) }
    }

    public func save(_ project: Project) throws {
        guard project.id == UUID(uuidString: folder.lastPathComponent), !project.clips.isEmpty else {
            throw CocoaError(.fileWriteUnknown)
        }
        let data = try JSONEncoder().encode(project)
        if good == nil { _ = try? load() }
        // Keep the last readable revision even when saving after a recovery. A first save is its own backup.
        try (good ?? data).write(to: backup, options: .atomic)
        try data.write(to: primary, options: .atomic)
        good = data
    }

    /// Makes a recovered revision the current one, and sets the unreadable file aside instead of writing over it.
    public func repair(with project: Project) throws {
        if FileManager.default.fileExists(atPath: primary.path) {
            try? FileManager.default.removeItem(at: damaged)
            try FileManager.default.moveItem(at: primary, to: damaged)
        }
        try save(project)
    }

    /// An import that stopped early leaves a folder with at most a poster. There is no project in it to warn about.
    public var isEmpty: Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        return files.allSatisfy { $0 == "poster.jpg" || $0.hasPrefix(".") }
    }

    private var unfinished: URL { folder.appending(path: ".unfinished") }

    /// Joining several videos takes minutes. If LineCut closes meanwhile, the copies would stay behind without a project.
    public func markUnfinished() { try? Data().write(to: unfinished) }
    public func markFinished() { try? FileManager.default.removeItem(at: unfinished) }
    /// Only while nothing was saved: a project that has a manifest is never thrown away.
    public var isUnfinished: Bool {
        FileManager.default.fileExists(atPath: unfinished.path)
            && !Self.manifests.contains { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
    }

    /// A folder that is already gone counts as deleted.
    public func delete() throws {
        do { try FileManager.default.removeItem(at: folder) }
        catch CocoaError.fileNoSuchFile {}
    }

    /// Replaced B-roll stays while an edit can be undone. Once the app reopens, only files a saved revision names are needed.
    public func removeUnusedLayers() {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("broll-") }
        guard !files.isEmpty else { return }
        let saved = Self.manifests.compactMap { try? Data(contentsOf: folder.appending(path: $0)) }.map { String(decoding: $0, as: UTF8.self) }
        guard !saved.isEmpty else { return }
        for file in files where !saved.contains(where: { $0.contains(file) }) { try? FileManager.default.removeItem(at: folder.appending(path: file)) }
    }

    // MARK: Exports

    private static var exports: URL { FileManager.default.temporaryDirectory.appending(path: "Exports") }

    /// A path of its own for each export, under the name people see when they share it.
    public static func exportURL(_ name: String = "LineCut video.mp4") throws -> URL {
        let folder = exports.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: name)
    }

    public static func removeExport(_ url: URL) { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    /// Clears what earlier launches left, including the single file older versions wrote.
    public static func removeAllExports() {
        try? FileManager.default.removeItem(at: exports)
        for name in ["LineCut video.mp4", "CapAI cut.mp4", "Keel cut.mp4"] { try? FileManager.default.removeItem(at: .temporaryDirectory.appending(path: name)) }
    }
}
