import Foundation

/// A run of pieces that moves as one. Trims are seconds taken off each end; negative gives some back.
public struct Scene: Codable, Equatable, Identifiable, Sendable {
    public var first: Int
    public var last: Int
    public var trimStart = 0.0
    public var trimEnd = 0.0
    public var id: Int { first }
    public init(_ first: Int, _ last: Int) { self.first = first; self.last = last }
}

/// A video file in the project. Clips sit one after another on a single clock, so a time names one moment of one clip.
public struct Clip: Codable, Equatable, Sendable {
    public var file: String
    public var info: SourceInfo
    public var start: Double
    /// Where the face is, from the top left. Zooms and crops stay on it.
    public var focusX = 0.5
    public var focusY = 0.4
    /// The faces seen along the clip. Someone can sit left in one shot and right in the next.
    public var faces: [Face]?
    /// How a template shows this clip.
    public var dressing: Dressing?
    public var end: Double { start + info.duration }
    public init(file: String, info: SourceInfo, start: Double = 0) { self.file = file; self.info = info; self.start = start }

    /// A face, at a time counted from the clip's own start.
    public struct Face: Codable, Equatable, Sendable {
        public var at: Double, x: Double, y: Double
        public init(at: Double, x: Double, y: Double) { (self.at, self.x, self.y) = (at, x, y) }
    }

    var focus: CGPoint { CGPoint(x: focusX, y: focusY) }

    /// Where the face is in one part, or nothing when none was seen there.
    func focus(in span: Span) -> CGPoint? {
        let seen = (faces ?? []).filter { $0.at + start >= span.start && $0.at + start <= span.end }
        guard !seen.isEmpty else { return nil }
        return CGPoint(x: seen.map(\.x).sorted()[seen.count / 2], y: seen.map(\.y).sorted()[seen.count / 2])
    }
}

public struct Piece: Equatable, Sendable {
    public var clip: Int
    public var span: Span
    public init(clip: Int, span: Span) { self.clip = clip; self.span = span }
}

/// The one cut list, in playing order. Preview, captions and export all read it.
public struct CutPlan: Equatable, Sendable {
    public var pieces: [Piece]
    public var speed = 1.0
    public init(pieces: [Piece], speed: Double = 1) { self.pieces = pieces; self.speed = speed }

    public var length: Double { pieces.reduce(0) { $0 + $1.span.length } / speed }

    /// Where a source moment plays. A removed moment lands on the next one that stays.
    public func output(at source: Double) -> Double {
        var at = 0.0, next: (source: Double, output: Double)?
        for piece in pieces {
            if source >= piece.span.start, source < piece.span.end { return (at + source - piece.span.start) / speed }
            if piece.span.start > source, piece.span.start < next?.source ?? .infinity { next = (piece.span.start, at) }
            at += piece.span.length
        }
        return (next?.output ?? at) / speed
    }

    public func source(at output: Double) -> Double {
        var left = max(0, output * speed)
        for (index, piece) in pieces.enumerated() {
            // Exactly at a join means the start of the next piece. A rounding hair must not send the playhead across a reordered cut.
            if left < piece.span.length - (index + 1 < pieces.count ? 0.005 : 0) { return piece.span.start + max(0, left) }
            left -= piece.span.length
        }
        return pieces.last?.span.end ?? 0
    }

    func shown(_ word: Word) -> Span? {
        let middle = (word.start + word.end) / 2
        var at = 0.0
        for piece in pieces {
            if middle >= piece.span.start, middle < piece.span.end {
                return Span((at + max(0, word.start - piece.span.start)) / speed,
                            (at + min(piece.span.end, word.end) - piece.span.start) / speed)
            }
            at += piece.span.length
        }
        return nil
    }
}

extension Take {
    /// Adds another take after this one, on the same clock.
    public mutating func append(_ other: Take) {
        let next = (words.last?.id ?? -1) + 1
        words += other.words.enumerated().map { index, word in
            var word = word
            word.id = next + index
            word.start += duration
            word.end += duration
            return word
        }
        if let more = other.unread { unread = (unread ?? []) + more.map { Span($0.start + duration, $0.end + duration) } }
        duration += other.duration
    }

    /// Adds the next part of the same recording. Nothing is lost at the seam, and a pause across it stays one pause.
    mutating func join(_ next: Take) {
        let seam = duration, before = words.count
        append(next)
        guard before > 0, words.count > before else { return }
        let gap = words[before].start - words[before - 1].end
        if words[before - 1].kind == .pause, words[before].kind == .pause {
            words[before - 1].end = words[before].end
            words.remove(at: before)
        } else if words[before - 1].kind == .pause { words[before - 1].end = words[before].start }
        else if words[before].kind == .pause { words[before].start = words[before - 1].end }
        else if gap >= WordTimes.pause { words.insert(Word(id: 0, text: "", start: words[before - 1].end, end: words[before].start, auto: .pause, kind: .pause), at: before) }
        else { words[before - 1].end = seam; words[before].start = seam }
        for index in words.indices { words[index].id = index }
    }

    /// Scenes as filmed: a new one after each pause worth seeing, at each clip, or when one gets long.
    public func filmedScenes(clips: [Clip]) -> [Scene] {
        var out: [Scene] = [], count = 0, ended = false
        // A long one waits for its sentence to end, then for a comma or a pause, but not for ever.
        func full(_ before: Word) -> Bool { count >= 24 && ended || count >= 40 && (before.kind != .word || before.text.last.map { ",;:".contains($0) } == true) || count >= 60 }
        for (index, word) in words.enumerated() {
            let before = index > 0 ? words[index - 1] : nil
            let newClip = before.map { before in clips.contains { $0.start > 0 && before.start < $0.start && word.start >= $0.start - 0.001 } } ?? true
            if newClip || full(before!) || (before!.kind == .pause && before!.length >= 0.5) {
                out.append(Scene(word.id, word.id))
                count = 0
            } else { out[out.count - 1].last = word.id }
            count += 1
            if word.kind == .word { ended = word.text.last { !"\"'”’)".contains($0) }.map { ".!?…".contains($0) } == true }
        }
        return out
    }

    public func scenes(_ edits: Edits, clips: [Clip]) -> [Scene] { edits.scenes ?? filmedScenes(clips: clips) }
    public func words(in scene: Scene) -> [Word] {
        if scene.first >= 0, scene.first <= scene.last, scene.last < words.count,
           words[scene.first].id == scene.first, words[scene.last].id == scene.last {
            return Array(words[scene.first...scene.last])
        }
        return words.filter { $0.id >= scene.first && $0.id <= scene.last }
    }

    public func plan(_ edits: Edits, clips: [Clip], speed: Double = 1) -> CutPlan {
        let kept = kept(edits), scenes = scenes(edits, clips: clips)
        func clip(_ time: Double) -> Int { clips.lastIndex { time >= $0.start - 0.001 } ?? 0 }
        var owner: [Int: Int] = [:]
        for (index, scene) in scenes.enumerated() where scene.first <= scene.last { for id in scene.first...scene.last { owner[id] = index } }

        var spans = [[Span]](repeating: [], count: scenes.count)
        func add(_ word: Word, _ start: Double, _ end: Double) {
            guard let scene = owner[word.id], end > start else { return }
            if let last = spans[scene].last, start - last.end < 0.03, clip(last.start) == clip(start) { spans[scene][spans[scene].count - 1].end = max(last.end, end) }
            else { spans[scene].append(Span(start, end)) }
        }
        for (index, word) in words.enumerated() {
            if kept[index] { add(word, word.start, word.end); continue }
            guard word.kind == .pause else { continue }
            let breath = min(edits.tightness.breath, word.length / 3)
            // Speech needs a breath. Between two silent halves the cut lands exactly where it was made.
            if index > 0, kept[index - 1], words[index - 1].kind != .pause { add(words[index - 1], word.start, word.start + breath) }
            // The breath before a word travels with that word when scenes move.
            if index + 1 < words.count, kept[index + 1], words[index + 1].kind != .pause, clip(words[index + 1].start) == clip(word.start) { add(words[index + 1], word.end - breath, word.end) }
        }

        var pieces: [Piece] = []
        for (index, scene) in scenes.enumerated() where !spans[index].isEmpty {
            let home = clips[clip(spans[index][0].start)]
            let last = spans[index].count - 1
            spans[index][0].start = max(home.start, spans[index][0].start + scene.trimStart)
            spans[index][last].end = min(clips[clip(spans[index][last].start)].end, spans[index][last].end - scene.trimEnd)
            for span in spans[index] where span.length > 0.04 {
                // Every edge sits on a video frame, so picture and sound are cut at the same instant.
                let at = clip(span.start), source = clips[at], fps = source.info.fps
                let start = source.start + ((span.start - source.start) * fps + 0.001).rounded(.down) / fps
                let end = min(source.end, source.start + ((span.end - source.start) * fps - 0.001).rounded(.up) / fps)
                if let previous = pieces.last, previous.clip == at, start >= previous.span.start, start <= previous.span.end + 0.0005 {
                    pieces[pieces.count - 1].span.end = max(previous.span.end, end)
                } else if end > start { pieces.append(Piece(clip: at, span: Span(start, end))) }
            }
        }
        return CutPlan(pieces: pieces, speed: speed)
    }

    /// Sentences that still play, for shortening to a length.
    public func sentences(_ edits: Edits, clips: [Clip]) -> [[Word]] {
        let kept = Set(zip(words, kept(edits)).filter(\.1).map(\.0.id))
        var out: [[Word]] = []
        for scene in scenes(edits, clips: clips) {
            var line: [Word] = []
            for word in words(in: scene) where kept.contains(word.id) {
                line.append(word)
                if word.kind == .word, word.text.last.map({ ".!?".contains($0) }) == true { out.append(line); line = [] }
            }
            if line.contains(where: { $0.kind != .pause }) { out.append(line) }
        }
        return out
    }
}
