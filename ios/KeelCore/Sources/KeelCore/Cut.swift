import Foundation

// Product pipeline (see SPEECH-PIPELINE.md):
// SpeechAnalyzer transcribes on device. This file marks safe fillers, long pauses,
// and clear retakes so the editor can propose cuts. The person must review and
// confirm before export. Do not treat the automatic marks as the final cut.

public enum Reason: String, Codable, Sendable { case pause, filler, retake, shot }
public enum Kind: String, Codable, Sendable { case word, pause, sound }

/// One piece of a take. The pieces cover the source clip in order.
public struct Word: Codable, Identifiable, Equatable, Sendable {
    public var id: Int
    public var text: String
    public var start: Double
    public var end: Double
    public var auto: Reason?
    public var kind: Kind
    public var length: Double { end - start }

    public init(id: Int, text: String, start: Double, end: Double, auto: Reason? = nil, kind: Kind = .word) {
        self.id = id; self.text = text; self.start = start; self.end = end; self.auto = auto; self.kind = kind
    }
}

public enum Tightness: String, Codable, CaseIterable, Identifiable, Sendable {
    case loose, standard, tight
    public var id: Self { self }
    /// Pauses at least this long are shortened.
    var pause: Double { switch self { case .loose: 0.85; case .standard: 0.5; case .tight: 0.3 } }
    /// Air left on each side of a shortened pause.
    var breath: Double { switch self { case .loose: 0.15; case .standard: 0.1; case .tight: 0.05 } }
}

/// Everything the person decided. Kept apart from the automatic marks, so changing tightness never loses it.
public struct Edits: Codable, Equatable, Sendable {
    public var tightness = Tightness.standard
    public var keep: [Int: Bool] = [:]
    public var locked: Set<Int> = []
    public var fixed: [Int: String] = [:]
    /// The order of the cut. Nil until the person moves, splits or trims something.
    public var scenes: [Scene]?
    public init() {}

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        tightness = try box.decodeIfPresent(Tightness.self, forKey: .tightness) ?? .standard
        keep = try box.decodeIfPresent([Int: Bool].self, forKey: .keep) ?? [:]
        locked = try box.decodeIfPresent(Set<Int>.self, forKey: .locked) ?? []
        fixed = try box.decodeIfPresent([Int: String].self, forKey: .fixed) ?? [:]
        scenes = try box.decodeIfPresent([Scene].self, forKey: .scenes)
    }

    public func dropsByItself(_ word: Word) -> Bool {
        switch word.auto {
        case .filler, .retake: true
        case .pause: word.length >= tightness.pause
        case .shot, nil: false
        }
    }

    /// Ignores the neighbours. `Take.kept` is the full answer.
    func keeps(_ word: Word) -> Bool {
        if locked.contains(word.id) { return true }
        return keep[word.id] ?? !dropsByItself(word)
    }

    public mutating func toggle(_ word: Word, kept: Bool) {
        guard !locked.contains(word.id) else { return }
        keep[word.id] = word.kind != .pause && !kept == !dropsByItself(word) ? nil : !kept
    }

    public func text(_ word: Word) -> String { fixed[word.id] ?? word.text }
}

public struct Span: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var length: Double { end - start }
    public init(_ start: Double, _ end: Double) { self.start = start; self.end = end }

    /// In order, with neighbours that touch made one. Nil when there are none.
    static func joined(_ spans: [Span]) -> [Span]? {
        var out: [Span] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            if let last = out.last, span.start - last.end < 0.01 { out[out.count - 1].end = max(last.end, span.end) } else { out.append(span) }
        }
        return out.isEmpty ? nil : out
    }
}

public struct Take: Codable, Equatable, Sendable {
    public var words: [Word]
    public var duration: Double
    /// Stretches with sound in them whose words couldn't be read, while the rest of the video could. Nil when there are none.
    public var unread: [Span]?
    public init(words: [Word], duration: Double) { self.words = words; self.duration = duration }

    /// Which pieces stay. A pause beside a cut word goes with it, or it would leave a blip of silence.
    public func kept(_ edits: Edits) -> [Bool] {
        let quiet = isQuiet
        let own = words.map { quiet && $0.kind == .pause ? edits.locked.contains($0.id) || edits.keep[$0.id] ?? true : edits.keeps($0) }
        return words.indices.map { index in
            let word = words[index]
            guard own[index], word.kind == .pause, word.auto != .shot, edits.keep[word.id] == nil, !edits.locked.contains(word.id) else { return own[index] }
            return (index == 0 || own[index - 1]) && (index + 1 == words.count || own[index + 1])
        }
    }

    /// Nearly all silence and no words, like a screen recording. Its quiet is the video, so nothing goes by itself.
    public var isQuiet: Bool {
        !hasWords && words.filter { $0.kind == .pause }.reduce(0) { $0 + $1.length } > duration * 0.8
    }

    public func line(_ edits: Edits) -> String {
        words.filter { $0.kind == .word && edits.keeps($0) }.map(edits.text).joined(separator: " ")
    }

    /// Music, crowds and game sound leave many sounds that are not words.
    public var soundsUnclear: Bool {
        let sounds = words.filter { $0.kind == .sound }
        let wordless = sounds.reduce(0) { $0 + $1.length }
        let spoken = words.filter { $0.kind == .word }.reduce(0) { $0 + $1.length }
        return sounds.count >= 3 && spoken > 0 && wordless / (spoken + wordless) > 0.15
    }

    public var hasWords: Bool { words.contains { $0.kind == .word } }
}

