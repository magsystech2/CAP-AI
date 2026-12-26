import Foundation

/// Where the videos of a Multi run wait, so closing LineCut doesn't lose them.
struct QueueShelf: Sendable {
    struct Entry: Codable { var id: UUID, name: String, files: [String], manual: Bool, plain: Bool }

    private let folder = URL.applicationSupportDirectory.appending(path: "Waiting")
    private var list: URL { folder.appending(path: "queue.json") }
    /// Always left free for the projects themselves.
    private static let spare: Int64 = 2_000_000_000

    /// What was waiting last time. Anything the list doesn't name is thrown away.
    func open() -> [Entry] {
        let manager = FileManager.default
        let entries = ((try? Data(contentsOf: list)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? [])
            .filter { !$0.files.isEmpty && $0.files.allSatisfy { manager.fileExists(atPath: folder.appending(path: $0).path) } }
        let named = Set(entries.flatMap(\.files))
        for file in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file != list && file.lastPathComponent != "queue.json" && !named.contains(file.lastPathComponent) {
            try? manager.removeItem(at: file)
        }
        return entries
    }

    func save(_ entries: [Entry]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: list, options: .atomic)
    }

    /// Takes over a video. Nil, with the video gone, when there isn't room to keep it.
    @concurrent func put(_ url: URL) async -> String? {
        let name = "\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension)"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var place = folder, flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try? place.setResourceValues(flags)
            let free = (try? FileManager.default.attributesOfFileSystem(forPath: folder.path)[.systemFreeSize] as? NSNumber)?.int64Value ?? .max
            guard free > Self.spare else { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.moveItem(at: url, to: folder.appending(path: name))
            return name
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    /// Hands out a copy, which takes no extra room on Apple's file system, so a failed try can be made again.
    func load(_ name: String) -> Library.Load {
        let kept = folder.appending(path: name)
        return {
            let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(kept.pathExtension)")
            try FileManager.default.copyItem(at: kept, to: copy)
            return copy
        }
    }

    func remove(_ names: [String]) { for name in names { try? FileManager.default.removeItem(at: folder.appending(path: name)) } }
}
