import Foundation

/// The automatic cuts for a video that still has most of its pauses, fillers and retakes. Shown before any of it is cut.
public struct FirstPass: Equatable, Sendable {
    public var edits: Edits
    /// What it would cut that plays now.
    public var cuts: Set<Int>
    public var removed: [Removed]
    /// The length of the cut afterwards.
    public var length: Double
}

extension Project {
    /// True while most of what goes by itself is still in, so the offer doesn't come back after a word or two is put back.
    public var wantsFirstPass: Bool {
        guard template == nil, deferredSpeech != true, !take.isQuiet else { return false }
        let out = insideOwnCuts, marked = take.words.filter { edits.dropsByItself($0) && !edits.locked.contains($0.id) && !out.contains($0.id) }
        return !marked.isEmpty && marked.count { edits.keep[$0.id] == true } * 2 > marked.count
    }

    /// Cuts made by hand and locked words stay as they are, and so does everything in `leaving`.
    public func firstPass(leaving: Set<Int> = []) -> FirstPass {
        var next = self
        for word in take.words where edits.keep[word.id] == true && (word.kind == .pause || word.auto != nil) && !leaving.contains(word.id) {
            next.edits.keep[word.id] = nil
        }
        let before = take.kept(edits), after = take.kept(next.edits)
        let cuts = Set(take.words.indices.filter { before[$0] && !after[$0] }.map { take.words[$0].id })
        let already = Dictionary(uniqueKeysWithValues: removed.map { ($0.reason, $0) })
        let new = next.removed.compactMap { item -> Removed? in
            let old = already[item.reason], count = item.count - (old?.count ?? 0)
            return count > 0 ? Removed(reason: item.reason, count: count, seconds: item.seconds - (old?.seconds ?? 0)) : nil
        }
        return FirstPass(edits: next.edits, cuts: cuts, removed: new, length: next.plan.length)
    }

    /// Brings a whole line back as it was said, even where the first pass would cut it.
    public mutating func restore(_ scene: Scene) { restore(take.words(in: scene)) }
    mutating func restore(_ words: [Word]) {
        for word in words where !edits.locked.contains(word.id) {
            edits.keep[word.id] = word.kind == .pause || word.auto != nil ? true : nil
        }
    }
}
