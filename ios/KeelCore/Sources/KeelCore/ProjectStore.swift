import Foundation

/// A project folder owns both revisions. Never load a copied manifest under the original ID.
public struct ProjectStore {
    private let folder: URL
    private var primary: URL { folder.appending(path: "project.json") }
    private var backup: URL { folder.appending(path: "project.previous.json") }

    public init(folder: URL) { self.folder = folder }

    private func decode(_ data: Data) throws -> Project {
        let project = try JSONDecoder().decode(Project.self, from: data)
        guard project.id == UUID(uuidString: folder.lastPathComponent), !project.clips.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return project
    }

    public func load() throws -> (project: Project, recovered: Bool) {
        do { return (try decode(Data(contentsOf: primary)), false) }
        catch { return (try decode(Data(contentsOf: backup)), true) }
    }

    public func save(_ project: Project) throws {
        guard project.id == UUID(uuidString: folder.lastPathComponent), !project.clips.isEmpty else {
            throw CocoaError(.fileWriteUnknown)
        }
        let data = try JSONEncoder().encode(project)
        // Keep the last readable revision even when saving after a recovery.
        if let old = try? Data(contentsOf: primary), (try? decode(old)) != nil {
            try old.write(to: backup, options: .atomic)
        } else if !FileManager.default.fileExists(atPath: backup.path) {
            try data.write(to: backup, options: .atomic)
        }
        try data.write(to: primary, options: .atomic)
    }

    public static func exportURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "CapAI-\(UUID().uuidString).mp4")
    }
}
