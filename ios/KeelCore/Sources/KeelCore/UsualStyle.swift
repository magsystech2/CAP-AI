import Foundation

/// The captions and pause length of the last video someone finished. New projects start with them.
public struct UsualStyle: Codable, Equatable, Sendable {
    public var captions: CaptionLook
    public var pacing: Tightness

    public init(_ project: Project) { (captions, pacing) = (project.look, project.edits.tightness) }

    /// Nothing worth mentioning when it is what every project starts with anyway.
    public var isStandard: Bool { captions == CaptionLook() && pacing == .standard }

    public func apply(to project: inout Project) { (project.look, project.edits.tightness) = (captions, pacing) }

    public static func clear(_ project: inout Project) { (project.look, project.edits.tightness) = (CaptionLook(), .standard) }

    public func isUsed(by project: Project) -> Bool { project.look == captions && project.edits.tightness == pacing }
}

/// Close matches for a search that found nothing.
public enum Nearest {
    public static func words(to query: String, in options: [String], limit: Int = 3) -> [String] {
        let query = plain(query)
        guard query.count >= 3 else { return [] }
        var seen = Set<String>(), scored: [(String, Int)] = []
        for option in options {
            let word = plain(option)
            guard word.count >= 3, word != query, seen.insert(word).inserted else { continue }
            let far = distance(query, word), allowed = max(1, min(query.count, word.count) / 3)
            let starts = min(query.count, word.count) >= 4 && (word.hasPrefix(query.prefix(4)))
            if far <= allowed || starts { scored.append((word, far)) }
        }
        return scored.enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.prefix(limit).map(\.element.0)
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where i <= a.count {
            var last = row[0]; row[0] = i
            for j in 1...max(1, b.count) where j <= b.count {
                let next = min(row[j] + 1, row[j - 1] + 1, last + (a[i - 1] == b[j - 1] ? 0 : 1))
                (last, row[j]) = (row[j], next)
            }
        }
        return row[b.count]
    }
}
