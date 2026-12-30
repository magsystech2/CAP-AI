import Foundation

/// A take that was filmed but isn't in a saved project yet. Nothing else has these pictures, so they stay on disk,
/// part by part, until a project holds them or the person throws them away.
public struct Recording: Identifiable, Equatable, Sendable {
    private struct Manifest: Codable { var files: [String]; var brief: String; var joined: Bool }
    private static let list = "recording.json"

    public let id: UUID
    public let folder: URL
    public private(set) var files: [String] = []
    public private(set) var brief = ""
    public private(set) var created = Date.now
    private var joined = false

    public var urls: [URL] { files.map { folder.appending(path: $0) } }

    init(root: URL) {
        id = UUID()
        folder = root.appending(path: id.uuidString)
    }

    init?(folder: URL) {
        guard let id = UUID(uuidString: folder.lastPathComponent),
              let found = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]) else { return nil }
        (self.id, self.folder) = (id, folder)
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        let parts = found.filter { $0.lastPathComponent.hasPrefix("part-") }.sorted { date($0) < date($1) }.map(\.lastPathComponent)
        if let data = try? Data(contentsOf: folder.appending(path: Self.list)), let saved = try? JSONDecoder().decode(Manifest.self, from: data) {
            (brief, joined) = (saved.brief, saved.joined)
            files = saved.files.filter { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
            // A part can be here without being listed, when the phone was full or LineCut closed right then.
            if !joined { files += parts.filter { !files.contains($0) } }
        } else { files = parts }
        created = date(folder)
    }

    private func save() throws {
        try JSONEncoder().encode(Manifest(files: files, brief: brief, joined: joined)).write(to: folder.appending(path: Self.list), options: .atomic)
    }

    /// Takes over a part that was just filmed. It is moved, so it needs no extra room.
    @discardableResult
    public mutating func add(_ part: URL, brief: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "part-\(UUID().uuidString).\(part.pathExtension)", place = folder.appending(path: name)
        try FileManager.default.moveItem(at: part, to: place)
        files.append(name)
        self.brief = brief
        // Without the list the part is still found by its name.
        try? save()
        return place
    }

    public mutating func removeLast() {
        guard let last = files.popLast() else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: last))
        try? save()
    }

    /// Makes one film of the parts. If that fails, they stay as they are and go in as separate clips.
    public mutating func join(brief: String) async {
        self.brief = brief
        try? save()
        guard files.count > 1, let films = try? await Media.join(urls, in: folder, removing: false) else { return }
        let before = self
        files = films.map(\.lastPathComponent)
        joined = true
        do { try save() } catch {
            for film in films where !before.files.contains(film.lastPathComponent) { try? FileManager.default.removeItem(at: film) }
            self = before
            return
        }
        for old in before.files where !files.contains(old) { try? FileManager.default.removeItem(at: folder.appending(path: old)) }
    }

    /// A copy to import, so a failed or stopped import never touches the take itself. On iPhone it shares the same storage.
    public static func copy(_ film: URL) throws -> URL {
        let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(film.pathExtension)")
        try FileManager.default.copyItem(at: film, to: copy)
        return copy
    }
}

public struct RecordingShelf: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public func start() -> Recording { Recording(root: root) }

    /// The takes still waiting, newest first. Not to be called while filming: folders with no film in them are cleared.
    public func waiting() -> [Recording] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let take = Recording(folder: folder) else { return nil }
            if take.files.isEmpty { try? FileManager.default.removeItem(at: folder); return nil }
            return take
        }.sorted { $0.created > $1.created }
    }

    public func remove(_ recording: Recording) { try? FileManager.default.removeItem(at: recording.folder) }
}
