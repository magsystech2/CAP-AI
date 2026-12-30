import Foundation

/// Which cuts LineCut made, and which of those the person has said yes to. Nothing is saved until the rest are looked at.
public struct SeenCuts: Codable, Equatable, Sendable {
    public var seen: Set<Int> = []
    /// Words taken out to fit a length or make a short. Nothing in the word itself says why it went.
    public var made: Set<Int> = []
    public init(seen: Set<Int> = [], made: Set<Int> = []) { (self.seen, self.made) = (seen, made) }
}

/// One stop in the review: a filler, a retake, all the long pauses together, or two lines that begin the same.
public struct ReviewItem: Equatable, Identifiable, Sendable {
    /// Alike is the only one that isn't cut. LineCut can't tell whether both lines were meant.
    public enum Why: String, Sendable { case filler, retake, pause, fitted, alike }
    public var why: Why
    public var ids: [Int]
    public var text: String
    /// The line that begins the same, for two that are alike.
    public var other: String?
    public var seconds: Double
    /// Where the first cut is, in the source.
    public var span: Span
    public var id: Int { ids[0] }
}

extension Project {
    public enum Maker: Sendable {
        /// The words were tapped, or shown and agreed to.
        case person
        /// Words were picked to fit a length or make a short.
        case fitter
        /// Anything else. What goes because of it has to be looked at.
        case rule
    }

    /// Words that are out because LineCut decided so.
    public var automaticCuts: Set<Int> {
        guard template == nil else { return [] }
        let made = review?.made ?? []
        return Set(zip(take.words, take.kept(edits)).compactMap { word, kept -> Int? in
            guard !kept else { return nil }
            switch edits.keep[word.id] {
            case nil: return edits.dropsByItself(word) ? word.id : nil
            case false: return made.contains(word.id) ? word.id : nil
            default: return nil
            }
        })
    }

    /// Empty for projects made before there was a review, until something new is cut from them.
    public var unreviewed: Set<Int> { review.map { automaticCuts.subtracting($0.seen) } ?? [] }
    public var needsReview: Bool { !unreviewed.isEmpty }

    /// Says yes to every cut as it is now, and to keeping the lines that were asked about.
    public mutating func confirmCuts(asked: Set<Int> = []) {
        guard review != nil || !asked.isEmpty else { return }
        review = SeenCuts(seen: (review?.seen ?? []).union(automaticCuts).union(asked), made: review?.made ?? [])
    }

    /// Lines that begin the same and then say different things, while both still play and nobody has said that is right.
    public var alikeItems: [ReviewItem] {
        // The rules for retakes are English.
        guard template == nil, deferredSpeech != true, hearsFillers || take.words.contains(where: { $0.auto == .retake }) else { return [] }
        let words = take.words, plays = take.kept(edits), seen = review?.seen ?? []
        func said(_ range: Range<Int>) -> String { range.filter { words[$0].kind == .word && plays[$0] }.map { edits.text(words[$0]) }.filter { !$0.isEmpty }.joined(separator: " ") }
        return WordTimes.repeats(in: words).alike.compactMap { pair in
            let early = pair.early.filter { words[$0].kind != .pause && words[$0].auto != .filler }, late = pair.late.filter { words[$0].kind == .word && words[$0].auto != .filler }
            guard early.allSatisfy({ plays[$0] && !edits.locked.contains(words[$0].id) }), late.allSatisfy({ plays[$0] }), !early.allSatisfy({ seen.contains(words[$0].id) }) else { return nil }
            return ReviewItem(why: .alike, ids: early.map { words[$0].id }, text: said(pair.early), other: said(pair.late),
                              seconds: early.reduce(0) { $0 + words[$1].length }, span: Span(words[pair.early.lowerBound].start, words[pair.late.upperBound - 1].end))
        }
    }

    /// Call after an edit, with the project as it was before.
    public mutating func noteCuts(since old: Project, by maker: Maker) {
        guard template == nil else { return }
        let had = old.automaticCuts
        if review == nil {
            let gone = Set(zip(take.words, take.kept(edits)).filter { !$1 }.map(\.0.id))
            let before = Set(zip(old.take.words, old.take.kept(old.edits)).filter { !$1 }.map(\.0.id))
            guard maker == .fitter ? !gone.isSubset(of: before) : maker == .rule && !automaticCuts.isSubset(of: had) else { return }
            review = SeenCuts(seen: had)
        }
        switch maker {
        case .person: review!.seen.formUnion(automaticCuts.subtracting(had))
        case .fitter:
            let kept = Dictionary(uniqueKeysWithValues: zip(old.take.words.map(\.id), old.take.kept(old.edits)))
            let waiting = old.unreviewed
            for word in take.words where edits.keep[word.id] == false && (kept[word.id] != false || waiting.contains(word.id)) {
                review!.made.insert(word.id)
                review!.seen.remove(word.id)
            }
        case .rule: break
        }
    }

    /// Undo steps back through edits, not through what the person has already looked at.
    public mutating func carryReview(from now: Project) {
        guard review != nil, let seen = now.review?.seen else { return }
        let words = Dictionary(uniqueKeysWithValues: now.take.words.map { ($0.id, $0) })
        review!.seen.formUnion(take.words.filter { seen.contains($0.id) && words[$0.id] == $0 }.map(\.id))
    }

    /// Groups cuts the way a person would look at them. Pauses come last, as one.
    public func reviewItems(_ cuts: Set<Int>) -> [ReviewItem] {
        var items: [ReviewItem] = [], run: [Word] = [], between: [Word] = [], pauses: [Word] = []
        func close() {
            pauses += between
            between = []
            guard let first = run.first, let last = run.last else { return }
            let spoken = run.filter { $0.kind != .pause }
            let why: ReviewItem.Why = spoken.contains { $0.auto == .retake } ? .retake : spoken.allSatisfy { $0.auto == .filler } ? .filler : .fitted
            let text = spoken.map { edits.text($0) }.filter { !$0.isEmpty }.joined(separator: " ")
            items.append(ReviewItem(why: why, ids: run.map(\.id), text: text, seconds: run.reduce(0) { $0 + $1.length }, span: Span(first.start, last.end)))
            run = []
        }
        for word in take.words {
            if word.kind == .pause { if cuts.contains(word.id) { between.append(word) } }
            else if cuts.contains(word.id) { run += run.isEmpty ? [] : between; if run.isEmpty { pauses += between }; between = []; run.append(word) }
            else { close() }
        }
        close()
        if let first = pauses.first {
            let air = 2 * edits.tightness.breath
            items.append(ReviewItem(why: .pause, ids: pauses.map(\.id), text: "", seconds: pauses.reduce(0) { $0 + max(0, $1.length - air) }, span: Span(first.start, first.end)))
        }
        return items
    }
}
