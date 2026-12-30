import Foundation

/// One line of the brief, and whether the words that play still say it.
public struct BriefLine: Equatable, Sendable {
    /// Unsure when something close to it plays, but a number, a day or a "not" differs, or some of its words are missing.
    public enum State: Int, Comparable, Sendable {
        case missing, unsure, kept
        public static func < (a: State, b: State) -> Bool { a.rawValue < b.rawValue }
    }
    /// The sentence that plays and comes closest.
    public struct Heard: Equatable, Sendable {
        public var text: String
        /// Its first and last word in the take.
        public var first: Int, last: Int
    }

    public var text: String
    public var state: State
    public var heard: Heard?
    public var isKept: Bool { state == .kept }
    public init(text: String, state: State, heard: Heard? = nil) { self.text = text; self.state = state; self.heard = heard }

    /// The most lines that are checked. A script for the camera can hold more.
    public static let limit = 40
    private static let small: Set = ["the", "a", "an", "and", "to", "of", "for", "it", "is"]

    /// The brief's sentences, up to the limit.
    public static func split(_ brief: String) -> [String] { Array(all(brief).prefix(limit)) }

    /// How many of its sentences are past the limit.
    public static func unchecked(_ brief: String) -> Int { max(0, all(brief).count - limit) }

    private static func all(_ brief: String) -> [String] {
        var out: [String] = []
        for row in brief.split(whereSeparator: \.isNewline) {
            for piece in sentences(String(row)) where !significant(piece).isEmpty { out.append(piece) }
        }
        return out
    }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = [], line = ""
        func close() {
            let done = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !done.isEmpty { out.append(done) }
            line = ""
        }
        for (index, mark) in zip(text.indices, text) {
            line.append(mark)
            let next = text.index(after: index)
            if "?!".contains(mark) || (mark == "." && (next == text.endIndex || text[next].isWhitespace)) { close() }
        }
        close()
        return out
    }

    static func significant(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !small.contains($0) }
    }

    struct Match: Equatable {
        var state = State.missing
        /// How many of its words come in the same order.
        var shared = 0
        /// Everything is there except a number or a day, or it says the opposite.
        var contradicts = false
    }

    /// Kept only when one sentence says all of it: every word that matters, the same numbers and days, and the same things denied.
    static func compare(_ line: Claim, _ said: Claim) -> Match {
        guard line.items.contains(where: said.has) else { return Match() }
        let shared = line.shared(with: said), lost = line.lost(in: said)
        let agrees = line.deniesTheSame(as: said)
        // With one word to go by, most of the small ones have to be there too.
        if line.items.count < 2 {
            let there = Set(said.all), most = line.all.count { there.contains($0) } * 5 >= line.all.count * 3
            guard lost.isEmpty, most || line.all.count < 3 else { return Match(shared: shared) }
            return Match(state: agrees ? .kept : .unsure, shared: shared, contradicts: !agrees)
        }
        let changed = line.isChanged(in: said)
        guard shared >= 2 || lost.isEmpty || changed else { return Match(shared: shared) }
        let together = line.isTogether(in: said)
        return Match(state: lost.isEmpty && agrees && shared >= 2 && together ? .kept : .unsure, shared: shared,
                     contradicts: line.items.count { !$0.isFact } >= 2 && (changed || lost.isEmpty && !agrees && together))
    }

    /// Whether a sentence says this line.
    static func matches(_ line: String, _ sentence: String) -> Bool { compare(Claim(line), Claim(sentence)).state == .kept }

    /// What the person said is right, as one text for the pair. It stops counting once either of the two changes.
    static func pair(_ line: String, _ heard: String) -> String { plain(line) + "\n" + plain(heard) }

    /// Without capitals, end marks and spare spaces, to tell whether two lines have the same words.
    public static func plain(_ text: String) -> String {
        let marks = CharacterSet(charactersIn: ".,;:!?…()\"'“”‘’-–—")
        return text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: marks) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Sentences taken apart, so a long take isn't read again for every line and every try at a shorter cut.
struct ClaimBook {
    private var known: [String: Claim] = [:]
    mutating func read(_ text: String) -> Claim {
        if let claim = known[text] { return claim }
        let claim = Claim(text)
        known[text] = claim
        return claim
    }
}

extension Project {
    /// The checklist, from the words that are kept now.
    public var briefLines: [BriefLine] {
        var book = ClaimBook()
        return briefLines(&book)
    }

    func briefLines(_ book: inout ClaimBook) -> [BriefLine] {
        let lines = BriefLine.split(brief)
        guard !lines.isEmpty else { return [] }
        let said = spoken(edits).map { ($0, book.read($0.text)) }
        return lines.map { line in
            let wanted = book.read(line)
            var best = BriefLine.Match(), heard: BriefLine.Heard?, against: BriefLine.Heard?
            for (sentence, claim) in said {
                var match = BriefLine.compare(wanted, claim)
                if match.state == .unsure, briefAgreed?.contains(BriefLine.pair(line, sentence.text)) == true { (match.state, match.contradicts) = (.kept, false) }
                // Said right once and wrong once still has to be looked at.
                if match.contradicts { against = sentence }
                guard match.state != .missing, (match.state, match.shared) >= (best.state, best.shared) else { continue }
                (best, heard) = (match, sentence)
            }
            if let against { return BriefLine(text: line, state: .unsure, heard: against) }
            return BriefLine(text: line, state: best.state, heard: heard)
        }
    }

    /// The sentences that play, in the order they were said. A clip always starts a new one.
    private func spoken(_ edits: Edits) -> [BriefLine.Heard] {
        var out: [BriefLine.Heard] = [], line: [Word] = [], clip = 0
        func close() {
            if let first = line.first, let last = line.last { out.append(.init(text: line.map(edits.text).filter { !$0.isEmpty }.joined(separator: " "), first: first.id, last: last.id)) }
            line = []
        }
        for word in take.words where word.kind == .word && edits.keeps(word) {
            while clip + 1 < clips.count, word.start >= clips[clip + 1].start - 0.001 { clip += 1; close() }
            line.append(word)
            if edits.text(word).last.map({ ".?!".contains($0) }) == true { close() }
        }
        close()
        return out
    }

    /// The person listened, and the sentence that plays does say this line.
    public mutating func agree(_ line: BriefLine) {
        guard let heard = line.heard else { return }
        briefAgreed = (briefAgreed ?? []).union([BriefLine.pair(line.text, heard.text)])
    }

    /// The edits with the best cut sentence for this line put back, or nil when nothing that was cut says it better.
    public func restoring(_ line: String) -> Edits? {
        func isCut(_ word: Word) -> Bool { word.kind == .word && word.auto != .filler && !edits.keeps(word) }
        func state(_ project: Project) -> BriefLine.State { project.briefLines.first { $0.text == line }?.state ?? .missing }
        // Everything that was said, in sentences. An "um" stays out even when its sentence comes back.
        var whole = edits
        for word in take.words where isCut(word) { whole.keep[word.id] = true }
        let wanted = Claim(line)
        let found = take.sentences(whole, clips: clips).filter { $0.contains(where: isCut) }.map { sentence in
            (sentence, BriefLine.compare(wanted, Claim(sentence.filter { $0.kind == .word }.map(edits.text).joined(separator: " "))))
        }
        func rank(_ match: BriefLine.Match) -> (Int, Int) { (match.state.rawValue, match.shared) }
        // The later of two equal lines is the better take.
        guard let most = found.map({ rank($0.1) }).max(by: <), most.0 > 0, let best = found.last(where: { rank($0.1) == most })?.0 else { return nil }
        var next = self
        if !BriefLine.split(brief).contains(line) { next.brief = line }
        let before = state(next)
        for word in best where isCut(word) { next.edits.keep[word.id] = true }
        return state(next) > before ? next.edits : nil
    }
}
