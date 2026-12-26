import Foundation

/// Choosing the earlier try at a line in place of the one LineCut kept.
extension Project {
    /// The later try at the same line: from where its words start again to the end of that sentence.
    public func laterTake(of item: ReviewItem) -> [Int]? {
        guard item.why == .retake, let last = item.ids.max() else { return nil }
        let gone = Set(item.ids)
        let early = take.words.filter { gone.contains($0.id) && $0.kind == .word && $0.auto == .retake }.map { WordTimes.plain($0.text) }
        let rest = take.words.filter { $0.id > last && $0.kind == .word && $0.auto != .filler }.prefix(30)
        let late = Array(rest)
        guard early.count >= 2, late.count >= 2,
              let at = late.indices.dropLast().first(where: { WordTimes.plain(late[$0].text) == early[0] && WordTimes.plain(late[$0 + 1].text) == early[1] }) else { return nil }
        let end = late[at...].firstIndex { $0.text.last.map { ".?!".contains($0) } ?? false } ?? min(late.count, at + early.count) - 1
        let ids = Set(late[at...end].map(\.id))
        // An "um" inside the later try goes and comes back with it.
        guard let low = ids.min(), let high = ids.max() else { return nil }
        return take.words.filter { $0.id >= low && $0.id <= high && $0.kind == .word }.map(\.id)
    }

    /// The earlier try plays and the later one doesn't.
    public func usesEarlier(_ item: ReviewItem) -> Bool {
        guard let later = laterTake(of: item) else { return false }
        let plays = Set(zip(take.words, take.kept(edits)).filter(\.1).map(\.0.id))
        return item.ids.contains(where: plays.contains) && !later.contains(where: plays.contains)
    }

    /// Swaps the two tries. False when a locked word is in the way.
    @discardableResult
    public mutating func swapTakes(_ item: ReviewItem) -> Bool {
        guard let later = laterTake(of: item), edits.locked.isDisjoint(with: item.ids + later) else { return false }
        let back = usesEarlier(item)
        for word in take.words where item.ids.contains(word.id) && word.kind != .pause { edits.keep[word.id] = back ? nil : word.auto == .filler ? nil : true }
        for word in take.words where later.contains(word.id) { edits.keep[word.id] = back ? nil : false }
        return true
    }
}
