import Foundation

public struct RawWord: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public init(_ text: String, _ start: Double, _ end: Double? = nil) {
        self.text = text; self.start = start; self.end = end ?? start
    }
}

/// Speech recognition says which words were spoken, but its pause edges are loose. So the edges of each
/// phrase come from the sound itself. Inside a phrase, a spoken copy of the same words shows where each one starts,
/// and the recogniser places them when there is no copy.
public enum WordTimes {
    static let hop = 0.01, pause = 0.28, tail = 0.12, stray = 0.6
    struct Timed { var text: String; var start: Double; var end: Double }

    /// Apple's recogniser marks words slightly early. This suited eight test voices with known word times best.
    public static let early = 0.04

    public static func take(raw: [RawWord], pcm: [Float], rate: Double, early: Double = early, copy: SpokenCopy? = nil) -> Take {
        let raw = raw.map { RawWord($0.text, $0.start + early, $0.end + early) }
        let sounds = findSounds(pcm, rate: rate)
        let timed = settleFillers(place(raw, on: sounds, shapes: copy?.starts.count == raw.count ? copy?.shapes(pcm) : nil), pcm, rate: rate)
        let duration = Double(pcm.count) / rate
        return Take(words: words(timed, duration: duration), duration: duration)
    }

    /// Stretches of sound above this recording's own room tone.
    public static func findSounds(_ pcm: [Float], rate: Double) -> [Span] {
        let step = Int(rate * hop), count = pcm.count / step
        guard count > 2 else { return [] }
        var raw = [Float](repeating: 0, count: count)
        var last: Float = 0
        pcm.withUnsafeBufferPointer { pcm in
            for index in 0..<count {
                var sum: Float = 0
                for offset in index * step..<(index + 1) * step {
                    let sharp = pcm[offset] - 0.95 * last // plays down rumble, which hides quiet consonants
                    last = pcm[offset]
                    sum += sharp * sharp
                }
                raw[index] = (sum / Float(step)).squareRoot()
            }
        }
        let level = raw.indices.map { (raw[max(0, $0 - 1)] + raw[$0] + raw[min(count - 1, $0 + 1)]) / 3 }
        let sorted = level.sorted()
        let floor = sorted[count / 10], loud = sorted[count * 9 / 10]
        let on = max(floor * 2.2, loud * 0.06, 1e-5), off = max(floor * 1.45, loud * 0.02, 1e-5)

        var found: [Span] = []
        var index = 0
        while index < count {
            guard level[index] >= on else { index += 1; continue }
            var from = index, to = index
            while from > 0, level[from - 1] >= off { from -= 1 }
            while to < count - 1, level[to + 1] >= off { to += 1 }
            let start = Double(from) * hop, end = Double(to + 1) * hop
            if let last = found.last, start - last.end < 0.1 { found[found.count - 1].end = end }
            else { found.append(Span(start, end)) }
            index = to + 1
        }
        var merged: [Span] = []
        for sound in found where sound.length >= 0.03 {
            // The burst that ends "keeps" follows a short silence. It belongs to the word.
            if let last = merged.last, sound.start - last.end < 0.2, sound.length < 0.2 { merged[merged.count - 1].end = sound.end }
            else { merged.append(sound) }
        }
        return merged.filter { $0.length >= 0.07 }
    }

    static func place(_ raw: [RawWord], on sounds: [Span], shapes: SpokenCopy.Shapes? = nil) -> [Timed] {
        var groups = sounds.map { (sound: $0, words: [RawWord](), at: [Int]()) }
        var from = 0
        for (number, word) in raw.enumerated() {
            let time = (word.start + word.end) / 2
            var best: Int?
            var distance = stray
            for index in from..<max(from, sounds.count) {
                let sound = sounds[index]
                let away = time < sound.start ? sound.start - time : time > sound.end - 0.03 ? time - sound.end + 0.03 : 0
                if away < distance { distance = away; best = index }
            }
            guard let best else { continue } // a word over silence was not said
            from = best
            groups[best].words.append(word)
            groups[best].at.append(number)
        }
        return groups.flatMap { sound, words, at -> [Timed] in
            guard !words.isEmpty else { return [Timed(text: "", start: sound.start, end: sound.end)] }
            var near = words.map(\.start)
            if let shapes, at[at.count - 1] - at[0] == at.count - 1, let found = shapes.starts(of: at[0]..<at[0] + at.count, in: sound, near: near) { near = found }
            let room = min(0.02, sound.length / Double(words.count + 1))
            var starts = [sound.start]
            for index in words.indices.dropFirst() {
                let highest = sound.end - room * Double(words.count - index)
                starts.append(min(highest, max(starts[index - 1] + room, near[index])))
            }
            return words.indices.map {
                Timed(text: words[$0].text, start: starts[$0], end: $0 + 1 < starts.count ? starts[$0 + 1] : sound.end)
            }
        }
    }

    static let fillers: Set<String> = ["um", "umm", "uhm", "uh", "uhh", "er", "ah", "hmm", "hm"]
    static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
    static func isFiller(_ text: String) -> Bool { fillers.contains(plain(text)) }

    /// Moves the edges around a filler to the quietest moment nearby, so cutting it spares its neighbours.
    static func settleFillers(_ timed: [Timed], _ pcm: [Float], rate: Double) -> [Timed] {
        var out = timed
        let step = Int(rate * hop)
        for index in out.indices.dropFirst() {
            let before = out[index - 1], after = out[index]
            guard after.start - before.end <= 0.001, isFiller(before.text) || isFiller(after.text) else { continue }
            let low = max(before.start + 0.06, after.start - 0.15), high = min(after.end - 0.06, after.start + 0.15)
            var quiet = Float.infinity, edge = after.start
            var at = Int(low * rate)
            while Double(at + 2 * step) <= high * rate, at + 2 * step <= pcm.count {
                let sum = pcm[at..<at + 2 * step].reduce(0) { $0 + $1 * $1 }
                if sum < quiet { quiet = sum; edge = Double(at + step) / rate }
                at += step
            }
            out[index - 1].end = edge
            out[index].start = edge
        }
        return out
    }

    /// Words, then a pause for every silence of 0.28s or more. Shorter gaps are shared by their neighbours.
    static func words(_ timed: [Timed], duration: Double) -> [Word] {
        var out: [Word] = []
        var cursor = 0.0
        func rest(_ until: Double) {
            // Quiet word endings sink into room tone, so a phrase keeps a little of the pause after it.
            let from = !out.isEmpty && until - cursor >= 0.5 ? cursor + tail : cursor
            if !out.isEmpty { out[out.count - 1].end = from }
            out.append(Word(id: out.count, text: "", start: from, end: until, auto: .pause, kind: .pause))
        }
        for item in timed {
            var start = item.start
            let gap = start - cursor
            if gap >= pause { rest(start) }
            else if gap > 0, !out.isEmpty { start = cursor + gap / 2; out[out.count - 1].end = start }
            let spoken = !plain(item.text).isEmpty
            out.append(Word(id: out.count, text: spoken ? item.text : "", start: start, end: item.end,
                            auto: isFiller(item.text) ? .filler : nil, kind: spoken ? .word : .sound))
            cursor = item.end
        }
        if duration - cursor >= pause { rest(duration) }
        return markRetakes(markAsides(out))
    }

    /// Marks "like" and "you know" where they only fill time: said on their own, between commas or pauses.
    /// "I like it" and "do you know" mean something, so they are never marked.
    static func markAsides(_ words: [Word]) -> [Word] {
        var out = words
        func ends(_ word: Word, _ marks: String) -> Bool { word.text.last.map { marks.contains($0) } ?? false }
        for first in out.indices {
            for phrase in [["you", "know"], ["like"]] {
                let last = first + phrase.count - 1
                guard last < out.count, (first...last).allSatisfy({ out[$0].kind == .word && out[$0].auto == nil && plain(out[$0].text) == phrase[$0 - first] }) else { continue }
                let before = first > 0 ? out[first - 1] : nil, after = last + 1 < out.count ? out[last + 1] : nil
                let apart = before.map { $0.kind == .pause || $0.auto == .filler || ends($0, ",.?!") } ?? true
                let closed = ends(out[last], ",") || after?.kind == .pause || after?.auto == .filler || (before.map { ends($0, ",") } == true && ends(out[last], ".?!"))
                // Opening a sentence, only a comma says that it stands alone.
                let opens = before.map { ends($0, ".?!") } ?? true
                guard apart, closed, !opens || ends(out[last], ",") else { continue }
                for at in first...last { out[at].auto = .filler }
            }
        }
        return out
    }

    /// Marks the earlier attempt when a line is said again. The last complete take wins.
    static func markRetakes(_ words: [Word]) -> [Word] {
        let marked = repeats(in: words).cut
        return words.enumerated().map { index, word in
            var word = word
            if marked.contains(index) { word.auto = .retake }
            return word
        }
    }

    /// Two lines that begin the same and then say different things.
    struct Alike: Equatable { var early: Range<Int>; var late: Range<Int> }

    /// Which words are only an earlier try, and which lines just begin the same. "We ship on Monday. We ship on Friday."
    /// can be a slip or two facts, so both stay and the person is asked. Everything is a position in `words`.
    static func repeats(in words: [Word]) -> (cut: Set<Int>, alike: [Alike]) {
        struct Spoken { var at: Int; var key: String; var text: String; var start: Double; var opens: Bool }
        var spoken: [Spoken] = []
        for (at, word) in words.enumerated() where word.kind == .word && word.auto != .filler {
            let before = at > 0 ? words[at - 1] : nil
            let opens = before == nil || before!.kind != .word || before!.auto == .filler
                || before!.text.last.map { ".!?".contains($0) } == true
            spoken.append(Spoken(at: at, key: plain(word.text), text: word.text, start: word.start, opens: opens))
        }
        let count = spoken.count
        func same(_ a: Int, _ b: Int) -> Int {
            var run = 0
            while a + run < b, b + run < count, spoken[a + run].key == spoken[b + run].key { run += 1 }
            return run
        }
        func cue(_ index: Int) -> Bool {
            let key = spoken[index].key, before = index > 0 ? spoken[index - 1] : nil
            if key == "over" { return before?.key == "start" }
            guard key == "wait" || key == "sorry" else { return false }
            // "I can't wait" and "not sorry" are part of what is said.
            guard let before, !spoken[index].opens, before.text.last.map({ ",;:".contains($0) }) != true else { return true }
            return !(key == "wait" ? ["cant", "cannot", "couldnt", "dont", "didnt", "wont", "not", "to", "the", "a", "no", "long", "i", "you", "we", "they"]
                                   : ["not", "never", "feel", "felt"]).contains(before.key)
        }
        func ends(_ index: Int) -> Bool { !spoken[index].text.hasSuffix("..") && spoken[index].text.last.map { ".!?".contains($0) } == true }
        func claim(_ range: Range<Int>) -> Claim { Claim(range.map { spoken[$0].text }.joined(separator: " ")) }
        /// The later try, up to the end of its sentence.
        func later(_ next: Int, _ run: Int) -> Range<Int> {
            var end = next + run - 1
            while end + 1 < min(count, next + 24), !ends(end) { end += 1 }
            return next..<end + 1
        }
        /// Whether nothing goes missing with the earlier try: all of it is said again, or it was given up halfway through a long line.
        func isSaidAgain(_ first: Int, _ next: Int, _ run: Int) -> Bool {
            let between = next - first - run
            guard between > 0 else { return true }
            let early = claim(first..<next), late = claim(later(next, run)), lost = early.lost(in: late)
            guard early.deniesTheSame(as: late), !lost.contains(where: \.isFact) else { return false }
            let gone = lost.count + early.lostLight(in: late)
            return gone == 0 || (!ends(next - 1) && run >= 5 && gone <= (between <= 3 ? 3 : 1))
        }
        var drop = Set<Int>(), alike: [Alike] = []

        var first = 0
        while first < count {
            var jump: Int?
            var next = first + 3
            while next < count, next <= first + 24 {
                let run = same(first, next), between = next - first - run
                // "The first tip is to… The second tip is to…" is a list. A retake starts its line again.
                if run >= 3, between <= 12, between <= 3 || (spoken[first].opens && spoken[next].opens) {
                    if (first + run..<max(first + run, next)).contains(where: cue) || isSaidAgain(first, next, run) {
                        drop.formUnion(first..<next)
                        jump = next
                    } else {
                        if between <= run { alike.append(Alike(early: first..<next, late: later(next, run))) }
                        jump = first + run
                    }
                    break
                }
                next += 1
            }
            first = jump ?? first + 1
        }
        for end in 0..<count where end > 0 && cue(end) {
            search: for first in max(0, end - 12)..<max(max(0, end - 12), end - 1) {
                var next = end + 1
                while next < count, spoken[next].start - spoken[end].start <= 8 {
                    let run = same(first, next)
                    // "In the" can come back in any sentence. It has to be the very words before the cue, or say something.
                    if run >= 2, first + run >= end || !claim(first..<first + run).items.isEmpty { drop.formUnion(first..<next); break search }
                    next += 1
                }
            }
        }
        // Three lines in a row that begin the same are meant that way.
        let starts = Set(alike.map(\.early.lowerBound)), follows = Set(alike.map(\.late.lowerBound))
        let pairs = alike.filter { !starts.contains($0.late.lowerBound) && !follows.contains($0.early.lowerBound) && drop.isDisjoint(with: $0.early) && drop.isDisjoint(with: $0.late) }
        func positions(_ range: Range<Int>) -> Range<Int> { spoken[range.lowerBound].at..<spoken[range.upperBound - 1].at + 1 }
        return (Set(drop.map { spoken[$0].at }), pairs.map { Alike(early: positions($0.early), late: positions($0.late)) })
    }
}
