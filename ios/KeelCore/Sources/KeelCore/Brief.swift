import Foundation

/// One line of the brief, and whether the words that play still say it.
public struct BriefLine: Equatable, Sendable {
    public var text: String
    public var isKept: Bool
    public init(text: String, isKept: Bool) { self.text = text; self.isKept = isKept }

    private static let small: Set = ["the", "a", "an", "and", "to", "of", "for", "it", "is"]

    /// The brief's sentences, at most 12.
    public static func split(_ brief: String) -> [String] {
        var out: [String] = []
        for row in brief.split(whereSeparator: \.isNewline) {
            for piece in sentences(String(row)) where !significant(piece).isEmpty { out.append(piece) }
        }
        return Array(out.prefix(12))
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

    /// The most significant words of a line that one spoken sentence says in the same order.
    static func shared(_ line: String, _ sentence: String) -> Int {
        let wanted = significant(line), said = significant(sentence)
        var best = [Int](repeating: 0, count: said.count + 1)
        for word in wanted {
            var corner = 0
            for index in said.indices {
                let above = best[index + 1]
                best[index + 1] = word == said[index] ? corner + 1 : max(above, best[index])
                corner = above
            }
        }
        return best.last ?? 0
    }

    /// Two words in order are enough, or the only one. They have to come from one sentence, or any long take would seem to say everything.
    static func matches(_ line: String, _ sentence: String) -> Bool {
        let needed = min(2, significant(line).count)
        return needed > 0 && shared(line, sentence) >= needed
    }
}

extension Project {
    /// The checklist, from the words that are kept now.
    public var briefLines: [BriefLine] {
        let said = BriefLine.sentences(take.line(edits))
        return BriefLine.split(brief).map { line in BriefLine(text: line, isKept: said.contains { BriefLine.matches(line, $0) }) }
    }

    /// The edits with the best cut sentence for this line put back, or nil when the take never says it.
    public func restoring(_ line: String) -> Edits? {
        func isCut(_ word: Word) -> Bool { word.kind == .word && word.auto != .filler && !edits.keeps(word) }
        // Everything that was said, in sentences. An "um" stays out even when its sentence comes back.
        var whole = edits
        for word in take.words where isCut(word) { whole.keep[word.id] = true }
        let found = take.sentences(whole, clips: clips).filter { $0.contains(where: isCut) }.map { sentence in
            (sentence, BriefLine.shared(line, sentence.filter { $0.kind == .word }.map(edits.text).joined(separator: " ")))
        }
        // The later of two equal lines is the better take.
        guard let most = found.map(\.1).max(), let best = found.last(where: { $0.1 == most })?.0 else { return nil }
        var next = self
        for word in best where isCut(word) { next.edits.keep[word.id] = true }
        return BriefLine.sentences(take.line(next.edits)).contains { BriefLine.matches(line, $0) } ? next.edits : nil
    }
}
