import Foundation

/// Owns a temporary Transferable copy until a Finder job succeeds or is dismissed.
/// Library.add consumes each attempt, so a retry needs a fresh file URL.
public final class QueuedMovie: Sendable {
    private let source: URL

    /// Only pass an app-created disposable copy, never the user's original.
    public init(owningTemporaryCopy source: URL) { self.source = source }

    deinit { try? FileManager.default.removeItem(at: source) }

    public func makeAttempt() throws -> URL {
        let url = source.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(source.pathExtension)
        let files = FileManager.default
        do {
            try files.linkItem(at: source, to: url)
        } catch {
            try files.copyItem(at: source, to: url)
        }
        return url
    }
}
