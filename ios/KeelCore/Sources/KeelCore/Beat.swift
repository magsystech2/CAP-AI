import Foundation

/// How a tune counts: its speed, and the beats in a bar.
public struct Beat: Codable, Hashable, Sendable {
    public var perMinute: Double
    public var bar: Int
    public init(_ perMinute: Double, bar: Int = 4) { self.perMinute = perMinute; self.bar = bar }

    /// Seconds from one beat to the next.
    public var length: Double { 60 / perMinute }

    /// One place of a photo set, as far as a tune is concerned.
    struct Place {
        /// Seconds it stays without a tune.
        var length: Double
        var entrance = Dressing.Entrance.cut
        /// Seconds its words take to read.
        var reading = 0.0
        /// Seconds its clip can stay.
        var held = Double.infinity
    }

    /// How long each place stays, so that every photo changes on a beat and the video ends with a bar. Then it stays in time when it plays again.
    /// Of all the ways to do that, it takes the one closest to how the set is timed without a tune.
    func stays(_ places: [Place]) -> [Double] {
        // Photo sets are drawn at 30 frames a second.
        let frame = 1.0 / 30, whole = places.reduce(0) { $0 + $1.length }
        /// The beats each place gets, and how far that is from the set's own times.
        struct Way { var beats: [Int] = [], cost = 0.0 }
        /// The best way so far to end on each beat.
        var ways: [Way?] = [Way()]
        for (at, place) in places.enumerated() {
            let before = at > 0 ? places[at - 1] : nil, next = at + 1 < places.count ? places[at + 1] : nil
            // It starts a little before its own beat, and leaves a little before the next one's.
            let own = (before == nil ? 0 : place.entrance.lead) - (next?.entrance.lead ?? 0)
            let held = (place.held + frame / 2 - own) / length, most = Int(min(999, max(1, held)))
            let least = min(most, max(1, Int(((place.reading - own) / length - 0.03).rounded(.up))))
            let far = min(most, max(least + 2 * bar, Int((2.5 * place.length / length).rounded(.up))))
            var longer = [Way?](repeating: nil, count: ways.count + far)
            for beats in least...far {
                let off = log(Double(beats) * length / place.length), shape = off * off * (off < 0 ? 1.5 : 1)
                for (end, way) in ways.enumerated() {
                    guard let way else { continue }
                    let left = (end + beats) % bar
                    var cost = way.cost + shape
                    // A clip that can't last a beat leaves early anyway, so the photo before it need not leave its bar for that.
                    if let next, left > 0, held >= 1 {
                        // Flights end with a bar. The middle of one is nearly as good for the rest, and quick photos change on any beat.
                        if next.entrance == .through { cost += 10 } else if min(place.length, next.length) >= 1 { cost += left * 2 == bar ? 0.05 : 2 }
                    } else if next == nil, left > 0 { cost += 5 }
                    // Places that are about as long as each other stay that way. Only the last one may wait for the bar to end.
                    if let before, let last = way.beats.last, beats < last || (beats > last && next != nil), max(place.length, before.length) < 1.2 * min(place.length, before.length) { cost += 0.2 }
                    if cost < longer[end + beats]?.cost ?? .infinity { longer[end + beats] = Way(beats: way.beats + [beats], cost: cost) }
                }
            }
            ways = longer
        }
        func cost(_ way: Way) -> Double { let off = log(Double(way.beats.reduce(0, +)) * length / whole); return way.cost + 2 * off * off }
        var cuts = [0.0], end = 0
        for (at, beats) in (ways.compactMap { $0 }.min { cost($0) < cost($1) }?.beats ?? []).enumerated() {
            end += beats
            cuts.append((Double(end) * length / frame).rounded() * frame - (at + 1 < places.count ? places[at + 1].entrance.lead : 0))
        }
        return zip(cuts, cuts.dropFirst()).map { $1 - $0 }
    }

    /// How long after its photo a line comes in that waits this long without a tune: on one of the next beats.
    func wait(_ delay: Double, _ entrance: Dressing.Entrance) -> Double {
        delay < entrance.lead ? delay : entrance.lead + (delay / 0.8).rounded(.up) * length
    }

    /// How long a clip can stay. A little at both ends is always put away, so that it can stay longer or shorter later without new pieces.
    static func room(_ info: SourceInfo) -> Double {
        let fps = max(1, info.fps)
        return info.duration < 0.3 ? info.duration : info.duration - 2 * (0.021 * fps).rounded(.up) / fps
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

extension Dressing.Entrance {
    /// How long before its beat a photo starts to come in. A cut is right on it, a move is half over there, and a flight has landed.
    var lead: Double { switch self { case .cut, .flash: 0; case .through: 17.0 / 30; default: 3.0 / 30 } }
}

extension Project {
    /// A photo set goes along when its tune changes: its photos stay as long as if it had been made with that one, or without any.
    public mutating func land(on beat: Beat?) {
        guard keepsBeat, let template else { return }
        let places = template.places(clips.count), held = clips.map { Beat.room($0.info) }
        let said = clips.map { clip in overlays.filter { $0.hold == .clip && $0.start >= clip.start - 0.001 && $0.start < clip.end - 0.001 }.map { (text: $0.text, delay: $0.delay) } }
        let stays = beat.map { template.stays(places, said: said, held: held, beat: $0) } ?? zip(places, held).map { min($0.length, $1) }
        for (at, part) in Beat.parts(stays, of: clips.map(\.info)).enumerated() {
            let from = clips[at].start + part.start, to = clips[at].start + part.end
            (take.words[3 * at].end, take.words[3 * at + 1].start) = (from, from)
            (take.words[3 * at + 1].end, take.words[3 * at + 2].start) = (to, to)
        }
        self.beat = beat
    }

    /// Whether a photo set is still laid out as it was made. Once someone has trimmed, moved, divided or taken out a photo, all of them stay where they are.
    public var keepsBeat: Bool {
        guard let template, template.keepsBeat, template.places(clips.count).count == clips.count, finish.speed == 1, edits.locked.isEmpty,
              let scenes = edits.scenes, scenes.count == clips.count, take.words.count == 3 * clips.count else { return false }
        return clips.indices.allSatisfy { at in
            let (clip, scene, words) = (clips[at], scenes[at], Array(take.words[(3 * at)..<(3 * at + 3)]))
            return scene == Scene(words[0].id, words[2].id) && words.map { edits.keep[$0.id] == true } == [false, true, false]
                && abs(words[0].start - clip.start) < 0.001 && abs(words[2].end - clip.end) < 0.001
        }
    }
}
