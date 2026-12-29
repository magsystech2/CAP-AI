import CoreGraphics
import Foundation

/// Where the finished video starts and ends.
extension Project {
    public enum End: Sendable { case start, end }

    /// Makes the video start or end at a moment of the source: everything the cut plays before it, or after it, goes, in whatever order the scenes are.
    /// A word that has begun stays whole, silence is cut right there, and what is locked stays. With the picture's size, text that comes together because of it is set apart.
    public mutating func trim(to end: End, at time: Double, in picture: CGSize? = nil) {
        guard let there = piece(at: time, for: end) else { return }
        guard there.divides else { return trim(to: end, there.id, going: there.goes, in: picture) }
        let old = self
        divide(at: time)
        // The half on the side that goes has a number of its own now.
        trim(to: end, end == .start ? there.id + 1 : there.id, going: false, in: nil)
        if let picture { setApart(since: old, in: picture) }
    }

    /// Makes the video start or end with this word.
    public mutating func trim(to end: End, with word: Int, in picture: CGSize? = nil) { trim(to: end, word, going: false, in: picture) }

    /// False when nothing would change, or nothing would be left to watch. The reach is that of this very cut.
    public func canTrim(to end: End, at time: Double, reach: Reach? = nil) -> Bool {
        let reach = reach ?? self.reach
        guard let there = piece(at: time, for: end, plays: reach.plays) else { return false }
        return there.divides || reach.edge(there.id, end, going: there.goes) != nil
    }
    public func canTrim(to end: End, with word: Int, reach: Reach? = nil) -> Bool { (reach ?? self.reach).edge(word, end, going: false) != nil }

    /// How far the start and the end can move. Worked out once for a cut, a button can ask about every moment while the video plays.
    public struct Reach: Sendable {
        /// Every piece in the order of the cut, and where each one stands in it.
        var order: [Int] = [], place: [Int: Int] = [:]
        var plays: Set<Int> = []
        /// From the first to the last that would go, and from the first to the last that is something to watch by itself.
        var goes: ClosedRange<Int>?, stays: ClosedRange<Int>?

        public init() {}

        /// Where the part that goes begins or ends. Nil when that is nothing, or all there is.
        func edge(_ id: Int, _ end: End, going: Bool) -> Int? {
            guard let at = place[id], let goes, let stays else { return nil }
            let edge = (end == .start) == going ? at + 1 : at
            let fits = end == .start ? goes.lowerBound < edge && edge <= stays.upperBound : stays.lowerBound < edge && edge <= goes.upperBound
            return fits ? edge : nil
        }
    }

    public var reach: Reach {
        let order = scenes.flatMap { take.words(in: $0) }, quiet = take.isQuiet
        var reach = Reach()
        reach.plays = Set(zip(take.words, take.kept(edits)).filter(\.1).map(\.0.id))
        reach.order = order.map(\.id)
        reach.place = Dictionary(zip(reach.order, reach.order.indices), uniquingKeysWith: { first, _ in first })
        func range(_ fits: (Word) -> Bool) -> ClosedRange<Int>? {
            guard let first = order.firstIndex(where: fits), let last = order.lastIndex(where: fits) else { return nil }
            return first...last
        }
        reach.goes = range { reach.plays.contains($0.id) && !edits.locked.contains($0.id) }
        // A short pause goes with the words beside it, so by itself it is nothing to watch.
        reach.stays = range { reach.plays.contains($0.id) && ($0.kind != .pause || $0.auto == .shot || quiet || edits.keep[$0.id] == true || edits.locked.contains($0.id)) }
        return reach
    }

    /// The piece at a moment, whether it is divided there, and otherwise whether it goes with the rest.
    private func piece(at time: Double, for end: End, plays: Set<Int>? = nil) -> (id: Int, divides: Bool, goes: Bool)? {
        guard let index = take.words.lastIndex(where: { $0.start <= time + 0.02 }) ?? take.words.indices.first else { return nil }
        let word = take.words[index]
        if word.kind == .word { return (word.id, false, end == .end && time <= word.start + 0.005) }
        guard plays?.contains(word.id) ?? take.kept(edits)[index], !edits.locked.contains(word.id) else { return (word.id, false, false) }
        if canDivide(at: time) { return (word.id, true, false) }
        let nearStart = time - word.start < word.end - time
        return (word.id, false, end == .start ? !nearStart : nearStart)
    }

    /// What plays before or after a piece and isn't locked, with what is cut there already. Nil when that is nothing, or all there is.
    private func beyond(_ id: Int, _ end: End, going: Bool) -> Set<Int>? {
        let reach = reach
        guard let edge = reach.edge(id, end, going: going) else { return nil }
        return Set(end == .start ? reach.order[..<edge] : reach.order[edge...]).subtracting(edits.locked)
    }

    private mutating func trim(to end: End, _ id: Int, going: Bool, in picture: CGSize?) {
        guard let out = beyond(id, end, going: going) else { return }
        let old = self, plays = Set(zip(take.words, take.kept(edits)).filter(\.1).map(\.0.id))
        // What was trimmed by hand belonged to the words that were first or last in their scene until now.
        if var list = edits.scenes {
            for index in list.indices where out.contains(where: { list[index].first <= $0 && $0 <= list[index].last && plays.contains($0) }) {
                if end == .start { list[index].trimStart = 0 } else { list[index].trimEnd = 0 }
            }
            edits.scenes = list
        }
        for id in out { edits.keep[id] = false }
        // The person took these out, so nobody has to look at them any more.
        review?.made.subtract(out)
        if let picture { setApart(since: old, in: picture) }
    }

    /// Text and stickers that show together now and didn't before move clear of each other.
    private mutating func setApart(since old: Project, in picture: CGSize) {
        let (then, now) = (old.plan, plan)
        for index in overlays.indices {
            let id = overlays[index].id, met = Set(old.company(of: id, in: then).map(\.id)), there = company(of: id, in: now)
            if there.contains(where: { !met.contains($0.id) }) { overlays[index].y = CaptionPainter.place(for: overlays[index], among: there, in: picture) }
        }
    }
}

/// Whole sentences.
extension Project {
    /// The sentence a word is in, with the pause after it. A pause to think begins a new line but not a new sentence. Where nothing says how sentences end, it is the line.
    public func sentence(around id: Int) -> [Word] {
        let words = take.words
        guard let at = words.firstIndex(where: { $0.id == id }) else { return [] }
        func ends(_ word: Word) -> Bool { word.kind == .word && (Self.endsSentence(word.text) || Self.endsSentence(edits.text(word))) }
        func newClip(_ index: Int) -> Bool { clips.contains { $0.start > 0 && words[index - 1].start < $0.start && words[index].start >= $0.start - 0.001 } }
        var (first, last) = (at, at)
        while first > 0, !newClip(first), !ends(words[first - 1]) { first -= 1 }
        while first < at, words[first].kind == .pause { first += 1 }
        while last + 1 < words.count, !ends(words[last]), !newClip(last + 1) { last += 1 }
        guard words.contains(where: ends), words[first...last].count(where: { $0.kind == .word }) <= 60 else {
            return scenes.first { $0.first <= id && id <= $0.last }.map { take.words(in: $0) } ?? [words[at]]
        }
        if words[last].kind != .pause, last + 1 < words.count, words[last + 1].kind == .pause, !newClip(last + 1) { last += 1 }
        return Array(words[first...last])
    }

    /// True while a word of the sentence still plays that isn't locked.
    public func plays(sentence words: [Word]) -> Bool {
        words.contains { $0.kind == .word && edits.keeps($0) && !edits.locked.contains($0.id) }
    }

    /// Cuts a sentence, or brings it back as it was said.
    public mutating func keep(sentence words: [Word], _ kept: Bool) {
        if kept { restore(words) } else { for word in words where !edits.locked.contains(word.id) { edits.keep[word.id] = false } }
        // The pause after it is cut or kept like any other.
        if kept, let last = words.last, last.kind == .pause, !edits.locked.contains(last.id) { edits.keep[last.id] = nil }
    }

    static func endsSentence(_ text: String) -> Bool { text.last { !"\"'”’)".contains($0) }.map { ".!?…".contains($0) } == true }
}
