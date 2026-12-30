import Foundation

/// A fixed position in a batch keeps duplicate titles distinct across retries.
public struct BatchOutput: Sendable {
    public let project: Project
    public let ranges: [Range<Double>]
    public let names: [String]
    private let split: OutputParts

    public init(project: Project, position: Int, split: OutputParts) {
        self.project = project
        self.split = split
        let parts = split.ranges(duration: project.plan.length)
        ranges = parts
        let words = project.title.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let stem = words.isEmpty ? "Cut" : String(words.unicodeScalars.prefix(40))
        let prefix = String(format: "%02d-", position) + stem
        names = parts.indices.map { prefix + String(format: "-Part-%03d.mp4", $0 + 1) }
    }

    /// One temporary directory per project. Publish all its parts together or none.
    public func render(folder: URL, painter: CaptionPainter, shortSide: Double,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> [URL] {
        try Task.checkCancellation()
        guard !project.needsReview else { throw MediaError.exportFailed("Review its cuts first.") }
        guard !ranges.isEmpty else { throw MediaError.exportFailed("Choose fewer or longer parts.") }
        let video = try await CutVideo.build(project, plan: project.plan, folder: folder,
            painter: painter, finish: project.finish, sounds: project.sounds, shortSide: shortSide)
        try Task.checkCancellation()
        let actual = split.ranges(duration: video.duration)
        guard actual.count == names.count else {
            throw MediaError.exportFailed("The rendered length changed the file count. Try equal parts.")
        }
        let base = try ProjectStore.exportURL()
        let urls = names.map { base.deletingLastPathComponent().appending(path: $0) }
        do {
            for (i, range) in actual.enumerated() {
                try Task.checkCancellation()
                try await video.export(to: urls[i], segment: range) { value in
                    progress((Double(i) + value) / Double(actual.count))
                }
            }
            try Task.checkCancellation()
            return urls
        } catch {
            ProjectStore.removeExport(base)
            throw error
        }
    }
}
