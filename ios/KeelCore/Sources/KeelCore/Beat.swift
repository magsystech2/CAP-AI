import Foundation

/// How a tune counts: its speed, and the beats in a bar.
public struct Beat: Hashable, Sendable {
    public var perMinute: Double
    public var bar: Int
    public init(_ perMinute: Double, bar: Int = 4) { self.perMinute = perMinute; self.bar = bar }

    /// Seconds from one beat to the next.
    public var length: Double { 60 / perMinute }

    /// How long each photo of 3D moments stays. Every flight is over on the first beat of a bar, and the video ends with a bar,
    /// so it stays in time when it plays again. `held` is how long each picture can stay: a clip that is too short leaves on an earlier beat.
    func stays(_ count: Int, title: String, ending: String, held: [Double] = []) -> [Double] {
        // Templates are drawn at 30 frames a second, and a flight is over 17 frames after it starts.
        let frame = 1.0 / 30, flight = 17 * frame
        /// One bar, or two where that is too short to read the words.
        func beats(_ text: String, less: Double) -> Int {
            let words = text.split(whereSeparator: \.isWhitespace).count, needed = words == 0 ? 1.2 : max(1.7, 0.4 + 0.25 * Double(words))
            return Double(bar) * length - less < needed ? bar * 2 : bar
        }
        var cuts = [0.0], landed = 0
        for at in 0..<count {
            let isFirst = at == 0, isLast = at == count - 1
            // The ending comes in half a second after its flight starts.
            let wanted = isFirst ? beats(title, less: isLast ? 0 : flight) : isLast ? beats(ending, less: 0.5 - flight) : bar
            // The flight to a photo is a part of its time.
            let own = (isFirst ? 0 : flight) - (isLast ? 0 : flight)
            // After one that left early, back to where the bars are.
            var next = (2 * landed + bar) / (2 * bar) * bar + wanted
            while held.indices.contains(at), next > landed + 1, Double(next - landed) * length + own > held[at] + frame / 2 { next -= 1 }
            landed = next
            cuts.append((Double(landed) * length / frame).rounded() * frame - (isLast ? 0 : flight))
        }
        return zip(cuts, cuts.dropFirst()).map { $1 - $0 }
    }

    /// How long a clip can stay. A little at both ends is always put away, so that it can stay longer or shorter later without new pieces.
    static func room(_ info: SourceInfo) -> Double {
        let fps = max(1, info.fps)
        return info.duration < 0.3 ? info.duration : info.duration - 2 * (0.021 * fps).rounded(.up) / fps
    }

    /// The part of each clip of 3D moments that plays, with a tune or without one.
    static func parts(of clips: [SourceInfo], texts: [String], beat: Beat?) -> [Span] {
        let held = clips.map(room), stays = Template.moments.slots(texts, beat: beat, held: held).map(\.length)
        // Without a beat to come back to, nothing makes up for a clip that is too short.
        return parts(beat == nil ? zip(stays, held).map { min($0, $1) } : stays, of: clips)
    }

    /// The middle of each clip, for as long as it stays. Each one ends on a frame of its own, so what it is off by the next one makes up for.
    static func parts(_ stays: [Double], of clips: [SourceInfo]) -> [Span] {
        var wanted = 0.0, now = 0.0
        return zip(stays, clips).map { stay, info in
            wanted += stay
            let fps = max(1, info.fps), length = min(room(info), ((wanted - now) * fps).rounded() / fps), from = ((info.duration - length) / 2 * fps + 0.001).rounded(.down) / fps
            now += length
            return Span(from, from + length)
        }
    }
}

extension Project {
    /// 3D moments goes along when its tune changes: its photos stay as long as if it had been made with that one, or without any.
    public mutating func land(on beat: Beat?) {
        guard keepsBeat, let first = clips.first, let last = clips.last else { return }
        func words(_ clip: Clip) -> String { overlays.first { $0.hold == .clip && $0.start >= clip.start - 0.001 && $0.start < clip.end - 0.001 }?.text ?? "" }
        let parts = Beat.parts(of: clips.map(\.info), texts: [words(first), words(last)], beat: beat)
        guard parts.count == clips.count else { return }
        for (at, part) in parts.enumerated() {
            let from = clips[at].start + part.start, to = clips[at].start + part.end
            (take.words[3 * at].end, take.words[3 * at + 1].start) = (from, from)
            (take.words[3 * at + 1].end, take.words[3 * at + 2].start) = (to, to)
        }
    }

    /// Whether 3D moments is still laid out as it was made. Once someone has trimmed, moved, divided or taken out a photo, all of them stay where they are.
    public var keepsBeat: Bool {
        guard template == .moments, finish.speed == 1, edits.locked.isEmpty, let scenes = edits.scenes, scenes.count == clips.count, take.words.count == 3 * clips.count else { return false }
        return clips.indices.allSatisfy { at in
            let (clip, scene, words) = (clips[at], scenes[at], Array(take.words[(3 * at)..<(3 * at + 3)]))
            return scene == Scene(words[0].id, words[2].id) && words.map { edits.keep[$0.id] == true } == [false, true, false]
                && abs(words[0].start - clip.start) < 0.001 && abs(words[2].end - clip.end) < 0.001
        }
    }
}
