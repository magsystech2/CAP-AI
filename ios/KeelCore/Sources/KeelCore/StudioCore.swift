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
    case tight = "Shorten pauses more"
    case tall = "Vertical crop"
    case black = "Replace background with black"
    case quiet = "Reduce room tone in speech gaps"
    case animated = "Animate highlighted captions"
    case noCaptions = "Turn captions off"

    /// The menu line the on-device model reads.
    private var meaning: String {
        switch self {
        case .reel: "Vertical reel style for Reels, Shorts, TikTok"
        case .tutorial: "Wide tutorial style"
        case .review: "Product review style"
        case .blur: "Blur the background behind me"
        case .duck: "Lower the music during speech"
        case .captions: "Highlight spoken words with captions"
        case .square: "Square crop"
        case .loose: "Keep longer pauses, slower pace"
        case .tight: "Shorten pauses, faster pace"
        case .tall: "Vertical crop only"
        case .black: "Remove the background, make it black"
        case .quiet: "Reduce noise, hiss and room tone between sentences"
        case .animated: "Animate captions or subtitles with a pop"
        case .noCaptions: "Turn captions off"
        }
    }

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
        case .tight: p.edits.tightness = .tight
        case .tall: p.finish.shape = .tall
        case .black: p.finish.replaceBackground = true; p.finish.portraitBlur = false
        case .quiet: p.finish.quietPauses = true
        case .animated: p.look.style = .pop; p.look.motion = .pop
        case .noCaptions: p.look.style = .off
        }
    }

    /// Edits in one group replace each other, so only the first of each is offered.
    private var group: Int {
        switch self {
        case .reel, .tutorial, .review: 0
        case .square, .tall: 1
        case .blur, .black: 2
        case .loose, .tight: 3
        case .captions, .animated, .noCaptions: 4
        case .duck: 5
        case .quiet: 6
        }
    }

    /// Word openings that show a request is about this edit. The model sometimes offers the whole menu for something it can't do.
    private var cues: [String] {
        switch self {
        case .reel: ["reel", "vertical", "short", "tiktok", "story", "stories"]
        case .tutorial: ["tutorial", "wide", "landscape", "lesson", "youtube", "how"]
        case .review: ["review", "product"]
        case .blur: ["blur", "bokeh", "soft", "focus"]
        case .black: ["black", "remov", "replac", "hid", "dark", "delet", "rid"]
        case .duck: ["music", "song", "duck"]
        case .quiet: ["nois", "hiss", "hum", "room", "quiet", "tone"]
        case .captions: ["caption", "subtitle", "highlight", "word", "text"]
        case .animated: ["animat", "bounc", "pop"]
        case .noCaptions: ["caption", "subtitle"]
        case .square: ["square", "1:1"]
        case .tall: ["vertical", "tall", "9:16", "portrait"]
        case .loose: ["pause", "loose", "slow", "breath", "air", "silence", "relax"]
        case .tight: ["pause", "tight", "fast", "snap", "silence", "quick", "punch"]
        }
    }

    /// Keeps what the request really mentions, one edit per group, presets first so the finer edits land on top.
    static func settle(_ picked: [StudioAction], for prompt: String) -> [StudioAction] {
        let said = prompt.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != ":" }
        func says(_ starts: [String]) -> Bool { said.contains { word in starts.contains { word.hasPrefix($0) } } }
        let picked = picked.map { action -> StudioAction in
            // The model mixes up which way the pauses go.
            if action == .loose, says(["short", "tight", "less", "fewer", "remov", "cut", "trim", "fast", "quick"]) { return .tight }
            if action == .tight, says(["long", "more", "loose", "slow", "relax"]), !says(["short", "tight"]) { return .loose }
            return action
        }
        var groups = Set<Int>()
        let fit = picked.filter { action in
            guard action.cues.contains(where: { cue in said.contains { $0.hasPrefix(cue) } }) else { return false }
            if action == .black, !said.contains(where: { $0.hasPrefix("background") || $0.hasPrefix("behind") || $0.hasPrefix("room") }) { return false }
            return groups.insert(action.group).inserted
        }
        return fit.filter { $0.group == 0 } + fit.filter { $0.group != 0 }
    }

    /// Follow-ups replace only competing requests. Apply the broad style before overrides.
    public static func refining(_ current: [StudioAction], with additions: [StudioAction]) -> [StudioAction] {
        var result = current
        for action in additions {
            result.removeAll { $0.group == action.group }
            result.append(action)
        }
        return result.filter { $0.group == 0 } + result.filter { $0.group != 0 }
    }

    /// Naming the wishes before choosing numbers makes the small model far more accurate.
    @Generable struct Proposal {
        @Guide(description: "What the request asks for, in a few words each") var wishes: [String]
        @Guide(description: "Menu numbers that do those things") var indices: [Int]
    }

    public static func suggest(_ prompt: String) async throws -> [StudioAction] {
        let menu = allCases.enumerated().map { "\($0.offset) \($0.element.meaning)" }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: """
        Match a request about a video to edits in this menu. The request may ask for one or more. Skip wishes the menu can't do.
        \(menu)
        """)
        let prompt = String(prompt.prefix(500))
        let response = try await session.respond(to: prompt, generating: Proposal.self, options: GenerationOptions(samplingMode: .greedy))
        return settle(response.content.indices.compactMap { allCases.indices.contains($0) ? allCases[$0] : nil }, for: prompt)
    }
}

extension Project {
    func speechWindows(_ cut: CutPlan, voices: [Span]) -> [Span] {
        var ranges = voices
        // Without a transcript, the sounds that aren't pauses are the best guess at speech.
        let kind = take.hasWords ? Kind.word : .sound
        for word in take.words where word.kind == kind {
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
        let required = BriefLine.split(brief).map(Claim.init)
        let scores = clips.enumerated().map { index, clip -> (Int, Int, Int) in
            let words = take.words.filter { $0.start >= clip.start && $0.start < clip.end }
            let text = words.filter { $0.kind == .word }.map(\.text).joined(separator: " ")
            // A line said right is worth two that only come close.
            let said = BriefLine.sentences(text).map(Claim.init)
            let hits = required.reduce(0) { sum, line in sum + (said.map { BriefLine.compare(line, $0).state.rawValue }.max() ?? 0) }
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
            "\(index + 1)\n\(stamp(line.start)) --> \(stamp(line.end))\n\(line.text)\n"
        }.joined(separator: "\n")
    }
}

/// Versions share the source clips. Only the chosen version enters the undo history.
public enum CutVersion: String, CaseIterable, Sendable {
    case natural = "Natural"
    case balanced = "Balanced"
    case quick = "Quick"

    public func make(from source: Project) -> Project {
        var result = source
        switch self {
        case .natural:
            result.edits.tightness = .loose
            result.finish.zoom = .off
        case .balanced:
            result.edits.tightness = .standard
            result.finish.zoom = .smooth
        case .quick:
            result.edits.tightness = .tight
            result.finish.zoom = .punch
            if source.hasTranscript && source.look.style != .off {
                result.look.style = .pop
                result.look.motion = .pop
                result.look.perLine = 3
            }
        }
        return result
    }
}
