import Foundation
import FoundationModels

public struct Cutaway: Codable, Equatable, Sendable {
    public var file: String
    public var start: Double
    public var length: Double
    public init(file: String, start: Double, length: Double) {
        self.file = file
        self.start = max(0, start)
        self.length = max(0.1, length)
    }
}

extension Take {
    public static func silent(_ seconds: Double) -> Take {
        Take(words: [Word(id: 0, text: "", start: 0, end: seconds, auto: .shot, kind: .pause)], duration: seconds)
    }
}

public struct CreatorStyle: Codable, Equatable, Sendable {
    let captions: CaptionLook
    let finish: Finish
    let pacing: Tightness
    public init(_ project: Project) {
        captions = project.look
        finish = project.finish
        pacing = project.edits.tightness
    }
    public func apply(to project: inout Project) {
        project.look = captions
        project.finish = finish
        project.edits.tightness = pacing
    }
}

public enum StudioAction: String, CaseIterable, Sendable {
    case reel = "Vertical reel"
    case tutorial = "Wide tutorial"
    case review = "Product review"
    case blur = "Blur background"
    case duck = "Lower music during speech"
    case captions = "Highlight spoken words"
    case square = "Square crop"
    case loose = "Keep longer pauses"

    public func apply(to p: inout Project) {
        switch self {
        case .reel:
            p.finish.whole = false
            p.finish.shape = .tall
            p.finish.zoom = .punch
            p.edits.tightness = .tight
            p.look.style = .pop
            p.finish.duckMusic = true
        case .tutorial:
            p.finish.shape = .wide
            p.finish.whole = true
            p.finish.zoom = .off
            p.edits.tightness = .loose
            p.look.style = .clean
        case .review:
            p.finish.whole = false
            p.finish.shape = .portrait
            p.finish.zoom = .smooth
            p.look.style = .block
            p.edits.tightness = .standard
            p.finish.duckMusic = true
        case .blur: p.finish.portraitBlur = true; p.finish.replaceBackground = false
        case .duck: p.finish.duckMusic = true
        case .captions: p.look.style = .pop
        case .square: p.finish.shape = .square
        case .loose: p.edits.tightness = .loose
        }
    }

    @Generable struct Proposal { var indices: [Int] }

    public static func suggest(_ prompt: String) async throws -> [StudioAction] {
        let menu = allCases.enumerated().map { "\($0.offset) \($0.element.rawValue)" }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: """
        Select only actions explicitly requested, using zero-based indices from this menu.
        If unsupported return no indices. Never invent actions.
        \(menu)
        """)
        let response = try await session.respond(to: String(prompt.prefix(500)), generating: Proposal.self)
        var seen = Set<Int>()
        return response.content.indices.compactMap { i in
            guard allCases.indices.contains(i), seen.insert(i).inserted else { return nil }
            return allCases[i]
        }
    }
}

extension Project {
    func speechWindows(_ cut: CutPlan, voices: [Span]) -> [Span] {
        var ranges = voices
        for word in take.words where word.kind == .word {
            if let segment = cut.shown(word) { ranges.append(Span(max(0, segment.start - 0.12), segment.end + 0.25)) }
        }
        var result: [Span] = []
        for span in ranges.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, last.end >= span.start {
                result[result.count - 1].end = max(last.end, span.end)
            } else { result.append(span) }
        }
        return result
    }

    /// A reversible selection on the existing project. Skip ranges that would remove a lock.
    public func isolate(_ ids: Set<Int>) -> Edits? {
        guard !ids.isEmpty, edits.locked.isSubset(of: ids) else { return nil }
        var next = edits
        for word in take.words { next.keep[word.id] = ids.contains(word.id) }
        return take.plan(next, clips: clips, speed: finish.speed).pieces.isEmpty ? nil : next
    }

    public func shortGroups(seconds: Double) -> [[Word]] {
        let lines = take.sentences(edits, clips: clips)
        var out: [[Word]] = [], group: [Word] = []
        var used = 0.0
        for line in lines {
            let length = line.reduce(0.0) { $0 + $1.length } / finish.speed
            if !group.isEmpty && used + length > seconds {
                out.append(group)
                group = []
                used = 0
            }
            group += line
            used += length
        }
        if !group.isEmpty { out.append(group) }
        return out
    }

    /// Compare recorded clips against the brief, preferring fewer disfluencies on ties.
    public func rankedTakes() -> [Int] {
        let required = BriefLine.split(brief)
        let scores = clips.enumerated().map { index, clip -> (Int, Int, Int) in
            let words = take.words.filter { $0.start >= clip.start && $0.start < clip.end }
            let text = words.filter { $0.kind == .word }.map(\.text).joined(separator: " ")
            let hits = required.filter { BriefLine.matches($0, text) }.count
            return (index, hits, words.filter { $0.auto == .filler || $0.auto == .retake }.count)
        }
        return scores.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            if a.2 != b.2 { return a.2 < b.2 }
            return a.0 < b.0
        }.map { $0.0 }
    }
}

extension Project {
    public func subtitleText() -> String {
        func stamp(_ time: Double) -> String {
            let ms = Int((max(0, time) * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return captions(plan).enumerated().map { index, line in
            let words = line.parts.map(\.text).joined(separator: " ")
            return "\(index + 1)\n\(stamp(line.start)) --> \(stamp(line.end))\n\(words)\n"
        }.joined(separator: "\n")
    }
}
