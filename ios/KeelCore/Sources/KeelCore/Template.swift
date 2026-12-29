import CoreText
import Foundation

/// How a template shows one clip, and how that clip comes in.
public struct Dressing: Codable, Equatable, Sendable {
    /// Filling the frame, as a printed photo, or as a small pile of them.
    /// Blur is a backdrop for words, inset puts color on black and white, and develop turns from one to the other.
    public enum Layout: String, Codable, Sendable { case full, card, stack, blur, inset, develop }
    /// Through flies past whoever stands in front, into the next photo.
    public enum Entrance: String, Codable, Sendable { case cut, fade, slide, rise, zoom, flash, spin, strips, sweep, through }
    public var layout: Layout
    public var entrance: Entrance
    /// Degrees.
    public var tilt = 0.0
    /// How much darker, so words stand out.
    public var dim = 0.0
    /// A camera move of its own, in place of the slow drift.
    public var move: PhotoMove?
    /// Words stand above the print, which sits lower and a little smaller, or at the top of a photo that fills the screen, which gets some shade there.
    /// Projects from before don't have this and keep their look.
    public var wordsOnTop: Bool?
    public init(_ layout: Layout, _ entrance: Entrance, tilt: Double = 0, dim: Double = 0) { (self.layout, self.entrance, self.tilt, self.dim) = (layout, entrance, tilt, dim) }
}

/// A ready-made edit: a set of timed places for photos and videos, with words, a background and moves of its own.
public enum Template: String, Codable, CaseIterable, Identifiable, Sendable {
    case moments, photoWords, storyText, photoDump, filmCuts, recap, oneDay, peopleFirst, threeWords, beforeAfter, list, quote, bigWords, birthday, holiday, product
    /// One picture each, brought to life. From TrendFrame.
    case photo3D, reveal, glowUp, heartbeat, orbit, beatDrop, memory, starfall, spinDrop
    case spotlight, drift, slowBurn, goldenHour, moonrise, pulse, breathe, ripple, flashback, beatCut, handheld, dreamFloat, vertigo
    public var id: Self { self }

    public var move: PhotoMove? { PhotoMove(rawValue: rawValue) }
    /// The camera moves through its photos, so it helps to know how near everything in them is.
    public var isDeep: Bool { self == .photo3D || self == .moments }

    /// Behind the printed photos. The blur is made from the photo itself.
    enum Paper: Sendable { case blur, colors((Double, Double, Double), (Double, Double, Double)) }
    enum Decor: Sendable { case none, confetti, snow, glow, stars }

    public struct Slot: Equatable, Sendable {
        public var length: Double
        public var dressing: Dressing
        /// Shows the picture of the place before it again.
        var again = false
    }

    /// Words the person can change.
    public struct Line: Sendable {
        public var prompt: String
        public var text: String
        /// The first place it shows on, and how many it stays for.
        var from: Int, places: Int
        var y: Double, size: Double
        var face: Face, color: Tint, back: Back, motion: Motion
        var tall = 0.24
        var delay: Double? = nil
        /// Where it goes in the shapes that aren't tall. They have less height, and no buttons drawn over them.
        var elsewhere: Double? = nil
    }

    public struct Media: Sendable {
        public var file: String, info: SourceInfo, focus: CGPoint?
        public init(file: String, info: SourceInfo, focus: CGPoint? = nil) { (self.file, self.info, self.focus) = (file, info, focus) }
    }

    public var title: String {
        switch self {
        case .photoDump: "Photo dump"; case .recap: "Recap"; case .birthday: "Birthday"; case .holiday: "Holiday"; case .bigWords: "Big words"; case .product: "Product"
        case .photoWords: "Photo words"; case .storyText: "Story text"; case .quote: "Quote"; case .filmCuts: "Film cuts"
        case .oneDay: "One day"; case .peopleFirst: "People first"; case .threeWords: "Three words"; case .beforeAfter: "Before & After"; case .list: "List"; case .moments: "3D moments"
        case .photo3D: "3D photo"; case .reveal: "The reveal"; case .glowUp: "Glow up"; case .heartbeat: "Heartbeat"; case .orbit: "Orbit"
        case .beatDrop: "Beat drop"; case .memory: "Memory glow"; case .starfall: "Starfall"; case .spinDrop: "Spin drop"
        case .spotlight: "Spotlight"; case .drift: "Drift"; case .slowBurn: "Slow burn"; case .goldenHour: "Golden hour"; case .moonrise: "Moonrise"
        case .pulse: "Pulse"; case .breathe: "Breathe"; case .ripple: "Ripple"; case .flashback: "Flashback"; case .beatCut: "Beat cut"
        case .handheld: "Handheld"; case .dreamFloat: "Dream float"; case .vertigo: "Vertigo"
        }
    }
    public var detail: String {
        switch self {
        case .moments: "Fly from photo to photo in 3D."
        case .photoDump: "Quick cuts and piles of prints."
        case .recap: "A calm look back at a year, a trip or a day."
        case .birthday: "Prints and confetti for someone you love."
        case .holiday: "Prints and falling snow."
        case .bigWords: "Your sentence, one huge word at a time."
        case .product: "Show a product, two reasons and a price."
        case .photoWords: "Your photo inside huge letters."
        case .storyText: "A few lines build up, then your photos."
        case .quote: "One photo, words that come slowly."
        case .oneDay: "Prints in order, each with its time."
        case .peopleFirst: "Slow, warm looks at the people you love."
        case .threeWords: "Three quiet words, a photo for each."
        case .beforeAfter: "How it was, then how it is now."
        case .list: "A title, then one thing on each photo."
        case .filmCuts: "Strips, light and black and white to color."
        case .photo3D: "One photo that moves in 3D."
        case .reveal: "Opens close and dark, then shows it all."
        case .glowUp: "From flat to bright and full of color."
        case .heartbeat: "A steady double pulse."
        case .orbit: "A slow circle with floating light."
        case .beatDrop: "Builds up, then lands with a flash."
        case .memory: "Warm, faded film with a light leak."
        case .starfall: "Night colors and falling stars."
        case .spinDrop: "Spins in and lands on your photo."
        case .spotlight: "Blurry, then light finds your subject."
        case .drift: "A calm glide with floating light."
        case .slowBurn: "Pulls you in under a warm flare."
        case .goldenHour: "Warm, low sun."
        case .moonrise: "Day turns to night and the moon comes up."
        case .pulse: "Quick zooms on a steady beat."
        case .breathe: "Slowly in, slowly out."
        case .ripple: "Waves spread from the middle."
        case .flashback: "Bright flashes of a memory."
        case .beatCut: "Snaps closer on every beat."
        case .handheld: "Shaky, grainy film camera."
        case .dreamFloat: "Weightless, soft and slow."
        case .vertigo: "Rushes in with a slight turn."
        }
    }

    var paper: Paper {
        switch self {
        case .moments, .photoDump, .recap, .bigWords, .photoWords, .storyText, .quote, .filmCuts, .peopleFirst, .threeWords, .beforeAfter, .list, .photo3D, .reveal, .glowUp, .heartbeat, .orbit, .beatDrop, .memory, .starfall, .spinDrop,
             .spotlight, .drift, .slowBurn, .goldenHour, .moonrise, .pulse, .breathe, .ripple, .flashback, .beatCut, .handheld, .dreamFloat, .vertigo: .blur
        case .oneDay: .colors((0.97, 0.95, 0.91), (0.93, 0.89, 0.82))
        case .birthday: .colors((1, 0.62, 0.72), (0.99, 0.82, 0.55))
        case .holiday: .colors((0.05, 0.3, 0.22), (0.02, 0.13, 0.12))
        case .product: .colors((0.99, 0.95, 0.88), (0.95, 0.85, 0.74))
        }
    }
    var decor: Decor {
        switch self { case .birthday: .confetti; case .holiday: .snow; case .recap, .orbit, .drift, .moonrise, .dreamFloat: .glow; case .starfall: .stars; default: .none }
    }

    /// TikTok, Reels and Shorts draw over the top 11% of a tall video, its bottom 22% and most of its right side,
    /// and TrendFrame's badge sits just above that. So the words stand together near the top: a first line, and a smaller second one.
    private static let first = 0.175, second = 0.243

    public var lines: [Line] {
        let year = Calendar.current.component(.year, from: .now)
        return switch self {
        case .moments: [
            Line(prompt: "Title", text: "GOOD TIMES", from: 0, places: 1, y: 0.2, size: 0.2, face: .poster, color: .white, back: .shadow, motion: .rise, tall: 0.14, elsewhere: 0.17),
            Line(prompt: "Ending, if you want one", text: "", from: -1, places: 1, y: 0.2, size: 0.2, face: .poster, color: .white, back: .shadow, motion: .rise, tall: 0.14, delay: 0.5, elsewhere: 0.17)]
        case .photoDump: [Line(prompt: "Title", text: "photo dump", from: 0, places: 1, y: 0.155, size: 0.15, face: .rounded, color: .white, back: .shadow, motion: .pop, tall: 0.1)]
        case .recap: [
            Line(prompt: "Title", text: "My \(year)", from: 0, places: 1, y: 0.48, size: 0.2, face: .serif, color: .white, back: .shadow, motion: .fade),
            Line(prompt: "Ending", text: "See you in \(year + 1)", from: -1, places: 1, y: 0.48, size: 0.13, face: .serif, color: .white, back: .shadow, motion: .fade)]
        case .birthday: [
            Line(prompt: "Title", text: "Happy birthday", from: 0, places: 99, y: Self.first, size: 0.125, face: .rounded, color: .white, back: .shadow, motion: .pop, tall: 0.1, elsewhere: 0.115),
            Line(prompt: "Name or message", text: "to my favorite person", from: 0, places: 99, y: Self.second, size: 0.075, face: .rounded, color: .white, back: .shadow, motion: .rise, tall: 0.07, elsewhere: 0.9)]
        case .holiday: [
            Line(prompt: "Title", text: "Happy holidays", from: 0, places: 99, y: Self.first, size: 0.125, face: .serif, color: .yellow, back: .shadow, motion: .fade, tall: 0.1, elsewhere: 0.115),
            Line(prompt: "Message", text: "from our home to yours", from: 0, places: 99, y: Self.second, size: 0.07, face: .serif, color: .white, back: .shadow, motion: .fade, tall: 0.07, elsewhere: 0.9)]
        case .bigWords: [Line(prompt: "Your sentence, up to 10 words", text: "Keep going you are so close", from: 0, places: 1, y: 0.5, size: 0.42, face: .poster, color: .white, back: .plain, motion: .pop, tall: 0.34)]
        case .photoWords: [
            Line(prompt: "First words", text: "You make every day", from: 0, places: 1, y: 0.5, size: 0.46, face: .poster, color: .white, back: .photo, motion: .words),
            Line(prompt: "Last words", text: "Feel like summer", from: 2, places: 1, y: 0.5, size: 0.46, face: .poster, color: .white, back: .photo, motion: .words)]
        case .storyText: [
            Line(prompt: "First line", text: "it started as", from: 0, places: 1, y: 0.33, size: 0.08, face: .clean, color: .white, back: .shadow, motion: .words, tall: 0.06),
            Line(prompt: "Second line", text: "just a quiet", from: 0, places: 1, y: 0.41, size: 0.15, face: .script, color: .white, back: .shadow, motion: .words, tall: 0.12, delay: 0.8),
            Line(prompt: "Third line", text: "little weekend", from: 0, places: 1, y: 0.5, size: 0.12, face: .serif, color: .white, back: .shadow, motion: .words, tall: 0.1, delay: 1.5),
            Line(prompt: "Big ending", text: "THEN THIS", from: 0, places: 1, y: 0.62, size: 0.26, face: .poster, color: .yellow, back: .shadow, motion: .pop, tall: 0.2, delay: 2.2)]
        case .quote: [
            Line(prompt: "Quote", text: "Go slowly, look around, and take the long way home.", from: 0, places: 1, y: 0.45, size: 0.115, face: .serif, color: .white, back: .shadow, motion: .words, tall: 0.45),
            Line(prompt: "Name, if you want one", text: "", from: 0, places: 1, y: 0.67, size: 0.055, face: .clean, color: .white, back: .shadow, motion: .fade, tall: 0.05, delay: 3, elsewhere: 0.76)]
        case .photo3D, .reveal, .glowUp, .heartbeat, .orbit, .beatDrop, .memory, .starfall, .spinDrop,
             .spotlight, .drift, .slowBurn, .goldenHour, .moonrise, .pulse, .breathe, .ripple, .flashback, .beatCut, .handheld, .dreamFloat, .vertigo:
            [Line(prompt: "Words, if you want them", text: "", from: 0, places: 1, y: 0.7, size: 0.13, face: self == .memory ? .script : .serif, color: .white, back: .shadow, motion: .rise, tall: 0.14, delay: 0.6)]
        case .oneDay: [Line(prompt: "Title", text: "One day", from: 0, places: 99, y: Self.first, size: 0.13, face: .serif, color: .black, back: .plain, motion: .fade, tall: 0.1, elsewhere: 0.115)]
            + zip(["First", "Second", "Third", "Fourth", "Fifth"], ["Morning", "Late morning", "Afternoon", "Evening", "Night"]).enumerated().map { at, words in
                Line(prompt: "\(words.0) photo", text: words.1, from: at, places: 1, y: Self.second, size: 0.075, face: .serif, color: .black, back: .plain, motion: .fade, tall: 0.07, elsewhere: 0.9)
            }
        case .peopleFirst: [
            Line(prompt: "Title", text: "my people", from: 0, places: 1, y: 0.5, size: 0.24, face: .script, color: .white, back: .shadow, motion: .fade),
            Line(prompt: "Ending", text: "always", from: -1, places: 1, y: 0.5, size: 0.24, face: .script, color: .white, back: .shadow, motion: .fade)]
        case .threeWords: zip(["First", "Second", "Third"], ["Rest", "Wander", "Repeat"]).enumerated().map { at, words in
            Line(prompt: "\(words.0) word", text: words.1, from: at, places: 1, y: 0.5, size: 0.24, face: .serif, color: .white, back: .shadow, motion: .fade)
        }
        case .beforeAfter: [
            Line(prompt: "First label", text: "Before", from: 0, places: 1, y: 0.19, size: 0.17, face: .serif, color: .white, back: .shadow, motion: .fade, tall: 0.14, elsewhere: 0.23),
            Line(prompt: "Second label", text: "After", from: 1, places: 1, y: 0.19, size: 0.17, face: .serif, color: .white, back: .shadow, motion: .rise, tall: 0.14, delay: 0.4, elsewhere: 0.23),
            Line(prompt: "What changed, if you want", text: "", from: 1, places: 1, y: 0.27, size: 0.085, face: .clean, color: .white, back: .shadow, motion: .rise, tall: 0.08, delay: 1, elsewhere: 0.85)]
        case .list: [Line(prompt: "Title", text: "5 small things I love", from: 0, places: 1, y: 0.48, size: 0.17, face: .serif, color: .white, back: .shadow, motion: .fade, tall: 0.36)]
            + zip(["First", "Second", "Third", "Fourth", "Fifth"], ["1. Golden evenings", "2. Long walks", "3. Good company", "4. City lights", "5. This face"]).enumerated().map { at, words in
                Line(prompt: "\(words.0) thing", text: words.1, from: at + 1, places: 1, y: 0.19, size: 0.09, face: .serif, color: .white, back: .shadow, motion: .rise, tall: 0.14, elsewhere: 0.82)
            }
        case .filmCuts: [Line(prompt: "Title", text: "One good day", from: 0, places: 1, y: 0.5, size: 0.17, face: .serif, color: .white, back: .shadow, motion: .fade)]
        case .product: [
            Line(prompt: "Product name", text: "Your product", from: 0, places: 1, y: 0.195, size: 0.14, face: .poster, color: .black, back: .plain, motion: .rise, tall: 0.14, elsewhere: 0.115),
            Line(prompt: "First reason", text: "Why people love it", from: 1, places: 1, y: 0.19, size: 0.08, face: .clean, color: .black, back: .light, motion: .rise, tall: 0.12, elsewhere: 0.78),
            Line(prompt: "Second reason", text: "One more good reason", from: 2, places: 1, y: 0.19, size: 0.08, face: .clean, color: .black, back: .light, motion: .rise, tall: 0.12, elsewhere: 0.78),
            Line(prompt: "Price", text: "$25", from: -1, places: 1, y: 0.162, size: 0.155, face: .poster, color: .red, back: .plain, motion: .pop, tall: 0.12, elsewhere: 0.13),
            Line(prompt: "What to do next", text: "Link in bio", from: -1, places: 1, y: 0.247, size: 0.065, face: .clean, color: .white, back: .dark, motion: .rise, tall: 0.05, elsewhere: 0.87)]
        }
    }

    /// The ones also laid out for a wide picture.
    public var suitsWide: Bool { [.recap, .filmCuts, .photoDump, .storyText].contains(self) }

    /// The words placed for a wide picture, where sizes are shares of its height.
    private var wideLines: [Line] {
        guard suitsWide else { return lines }
        /// How far down, how large, and the most height each may take.
        let places: [(y: Double, size: Double, tall: Double)] = switch self {
        case .photoDump: [(0.1, 0.12, 0.17)]
        case .storyText: [(0.17, 0.08, 0.12), (0.3, 0.14, 0.2), (0.455, 0.115, 0.17), (0.7, 0.27, 0.36)]
        default: [(0.5, 0.2, 0.5), (0.5, 0.15, 0.4)]
        }
        return zip(lines, places).map { line, place in
            var line = line
            (line.y, line.size, line.tall) = place
            return line
        }
    }

    private static func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).prefix(10).map(String.init) }

    /// Its words are near the top, so a cropped sample keeps that part.
    public var startsAtTop: Bool { [.moments, .oneDay, .birthday, .holiday, .product, .beforeAfter, .list].contains(self) }

    /// Whether its photos change on the beat of a tune. One photo alone has nothing to change to.
    public var keepsBeat: Bool { move == nil && self != .quote }

    /// The places to fill. Big words has one for each word. With a tune, they keep to its beat.
    public func slots(_ texts: [String], beat: Beat? = nil, held: [Double] = []) -> [Slot] {
        let all = places(max(1, texts.first.map { Self.words($0).count } ?? 1)), lines = said(texts, places: all.count)
        let words = all.indices.map { at in lines.filter { $0.from == at && $0.places == 1 }.map { (text: $0.text, delay: $0.line.delay) } }
        let stays = keepsBeat ? beat.map { self.stays(all, said: words, held: held, beat: $0) } : nil
        return all.enumerated().map { at, place in
            var slot = place
            if let stays { slot.length = stays[at] }
            // A white box reads well on any photo, and the list's own title stands in the middle.
            if startsAtTop { slot.dressing.wordsOnTop = [.card, .stack].contains(slot.dressing.layout) || self == .beforeAfter || (self == .list && at > 0) }
            if self == .moments {
                slot.dressing.move = .photo3D
                // Only the photos that have words need the shade behind them.
                slot.dressing.wordsOnTop = !words[at].isEmpty
            }
            return slot
        }
    }
    /// Every line that says something, with the place it comes in at and how many it stays for.
    private func said(_ texts: [String], places count: Int, wide: Bool = false) -> [(line: Line, text: String, from: Int, places: Int)] {
        var all: [(line: Line, text: String, from: Int, places: Int)] = []
        func add(_ line: Line, _ text: String, from: Int, places: Int) {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, (0..<count).contains(from) { all.append((line, text, from, places)) }
        }
        for (at, line) in (wide ? wideLines : lines).enumerated() {
            let text = texts.indices.contains(at) ? texts[at] : line.text
            if self == .bigWords { for (place, word) in Self.words(text).enumerated() { add(line, word.uppercased(), from: place, places: 1) } }
            else if self == .threeWords {
                add(line, text, from: at, places: 1)
                // All three together at the end.
                var last = line
                last.y = 0.32 + 0.14 * Double(at)
                add(last, text, from: 3, places: 1)
            } else { add(line, text, from: line.from < 0 ? count + line.from : line.from, places: line.places) }
        }
        return all
    }
    /// How long each place stays with a tune. `said` is what has to be read on it, and `held` how long its clip can stay.
    func stays(_ places: [Slot], said: [[(text: String, delay: Double?)]], held: [Double], beat: Beat) -> [Double] {
        beat.stays(places.enumerated().map { at, place in
            let entrance = place.dressing.entrance
            // One word is read at a glance.
            let reading = said[at].map { line in
                let words = line.text.split(whereSeparator: \.isWhitespace).count
                return (words > 1 ? 0.4 + 0.25 * Double(words) : 0) + (line.delay.map { beat.wait($0, entrance) } ?? 0)
            }.max() ?? 0
            // 3D moments flies on with every bar, and what it says stays a little longer.
            let flies = self == .moments
            return Beat.Place(length: flies ? Double(beat.bar) * beat.length : place.length, entrance: entrance, reading: flies && !said[at].isEmpty ? max(at == 0 ? 1.7 : 2.2, reading) : reading,
                              held: held.indices.contains(at) ? held[at] : .infinity)
        })
    }
    /// `words` is how many big words has, one on each place.
    func places(_ words: Int) -> [Slot] {
        func slot(_ length: Double, _ layout: Dressing.Layout, _ entrance: Dressing.Entrance, _ tilt: Double = 0, dim: Double = 0, again: Bool = false) -> Slot { Slot(length: length, dressing: Dressing(layout, entrance, tilt: tilt, dim: dim), again: again) }
        if let move {
            var one = slot(move.length, .full, .cut)
            one.dressing.move = move
            return [one]
        }
        switch self {
        case .photo3D, .reveal, .glowUp, .heartbeat, .orbit, .beatDrop, .memory, .starfall, .spinDrop,
             .spotlight, .drift, .slowBurn, .goldenHour, .moonrise, .pulse, .breathe, .ripple, .flashback, .beatCut, .handheld, .dreamFloat, .vertigo: return []
        case .moments: return [slot(2.6, .full, .cut)] + (0..<4).map { _ in slot(2.2, .full, .through) } + [slot(2.8, .full, .through)]
        case .photoDump: return [slot(1.6, .stack, .cut, -3), slot(0.5, .full, .flash), slot(0.5, .full, .cut), slot(0.5, .full, .cut), slot(0.9, .card, .spin, 5), slot(0.5, .full, .flash),
                                 slot(0.5, .full, .cut), slot(0.9, .card, .slide, -4), slot(0.5, .full, .flash), slot(1.6, .stack, .zoom, 3)]
        case .recap: return [slot(2.2, .full, .cut, dim: 0.35), slot(1.6, .full, .fade), slot(1.6, .full, .slide), slot(1.6, .full, .zoom), slot(1.6, .full, .rise), slot(1.6, .full, .fade), slot(2.4, .full, .fade, dim: 0.4)]
        case .birthday: return [slot(2, .card, .cut, -4), slot(1.6, .card, .spin, 5), slot(1.6, .card, .slide, -3), slot(1.6, .stack, .rise, 3), slot(1.6, .card, .spin, -5), slot(2.2, .card, .zoom, 2)]
        case .holiday: return [slot(2.2, .card, .cut, 3), slot(1.8, .card, .fade, -4), slot(1.8, .card, .slide, 4), slot(1.8, .stack, .fade, -2), slot(1.8, .card, .rise, 3), slot(2.4, .card, .fade, -2)]
        case .bigWords:
            return (0..<words).map { slot($0 + 1 == words ? 1.6 : 0.8, .full, $0 == 0 ? .cut : $0 % 3 == 0 ? .zoom : $0 % 3 == 1 ? .cut : .flash, dim: 0.35) }
        case .photoWords: return [slot(3.2, .full, .cut), slot(1.2, .full, .cut, again: true), slot(3, .full, .flash), slot(1.8, .full, .cut, again: true)]
        case .storyText: return [slot(4.6, .blur, .cut, dim: 0.94), slot(1.6, .full, .flash, again: true), slot(1.4, .full, .fade), slot(1.4, .full, .zoom), slot(2, .full, .fade)]
        case .quote: return [slot(7, .full, .cut, dim: 0.42)]
        case .filmCuts: return [slot(2, .develop, .cut, dim: 0.15), slot(1.3, .full, .strips), slot(1.4, .inset, .sweep), slot(1.2, .full, .strips), slot(1.8, .develop, .sweep), slot(1.4, .inset, .strips), slot(2, .full, .sweep)]
        case .oneDay: return [slot(2, .card, .cut), slot(1.8, .card, .fade), slot(1.8, .card, .fade), slot(1.8, .card, .fade), slot(2.4, .card, .fade)]
        case .peopleFirst: return [slot(2.6, .full, .cut, dim: 0.3), slot(2.6, .develop, .fade), slot(2.4, .card, .fade, -2), slot(2.6, .develop, .fade), slot(2.8, .full, .fade, dim: 0.35)]
        case .threeWords: return [slot(1.9, .full, .cut, dim: 0.3), slot(1.9, .full, .fade, dim: 0.3), slot(1.9, .full, .fade, dim: 0.3), slot(2.8, .blur, .fade, dim: 0.35, again: true)]
        case .beforeAfter: return [slot(2.2, .full, .cut, dim: 0.12), slot(3.4, .full, .sweep)]
        case .list: return [slot(2, .full, .cut, dim: 0.4), slot(1.8, .full, .slide, dim: 0.12), slot(1.8, .full, .slide, dim: 0.12), slot(1.8, .full, .slide, dim: 0.12), slot(1.8, .full, .slide, dim: 0.12), slot(2.4, .full, .zoom, dim: 0.12)]
        case .product: return [slot(2.2, .card, .cut, -2), slot(2, .full, .slide), slot(2, .full, .slide), slot(1.6, .stack, .zoom, 2), slot(2.6, .card, .rise, 2)]
        }
    }

    /// Which of the chosen pictures each place shows.
    public func pictures(_ texts: [String]) -> [Int] {
        var at = -1
        return slots(texts).map { if !$0.again || at < 0 { at += 1 }; return at }
    }
    /// How many different pictures there is room for.
    public func room(_ texts: [String]) -> Int { (pictures(texts).last ?? 0) + 1 }
    /// Photos become films this long, so every place can be filled, and there is room for a slower tune later.
    public func filmLength(_ texts: [String], beat: Beat? = nil) -> Double {
        func longest(_ beat: Beat?) -> Double { slots(texts, beat: beat).map(\.length).max() ?? 0 }
        return max(Still.length, longest(beat) + 0.5, keepsBeat ? longest(nil) * 1.9 : 0)
    }

    /// A normal project with everything in place. There is one clip for each place, in order.
    public func make(_ texts: [String], media: [Media], sound: Bool, wide: Bool = false, beat: Beat? = nil) -> Project? {
        let slots = slots(texts, beat: beat, held: media.map { Beat.room($0.info) })
        guard media.count == slots.count, !media.isEmpty else { return nil }
        // Without a beat to come back to, nothing makes up for a clip that is too short.
        let exact = keepsBeat ? Beat.parts(zip(slots, media).map { beat == nil ? min($0.length, Beat.room($1.info)) : $0.length }, of: media.map(\.info)) : nil
        /// The part of a clip that plays: from its middle, or all of a shorter one.
        func part(_ at: Int) -> Span {
            if let exact { return exact[at] }
            let room = media[at].info.duration - slots[at].length
            guard room > 0.1 else { return Span(0, media[at].info.duration) }
            let fps = media[at].info.fps, from = (room / 2 * fps).rounded(.down) / fps
            return Span(from, from + slots[at].length)
        }
        func clip(_ at: Int) -> Clip {
            var clip = Clip(file: media[at].file, info: media[at].info)
            if let focus = media[at].focus { (clip.focusX, clip.focusY) = (focus.x, focus.y) } else { clip.focusY = 0.5 }
            clip.dressing = slots[at].dressing
            // Filling a wide picture would cut most of an upright one away, so it is shown whole.
            if wide, suitsWide, media[at].info.height > media[at].info.width, [.full, .develop].contains(slots[at].dressing.layout) { clip.dressing?.layout = .card }
            return clip
        }
        func take(_ at: Int) -> Take {
            let part = part(at), whole = media[at].info.duration
            let edges = [0, part.start, part.end, whole]
            let words = zip(edges, edges.dropFirst()).filter { $1 - $0 > 0.02 }.enumerated().map { Word(id: $0.offset, text: "", start: $0.element.0, end: $0.element.1, auto: .pause, kind: .pause) }
            return Take(words: words, duration: whole)
        }
        var project = Project(title: title, clip: clip(0), take: take(0), hasTranscript: false, hearsFillers: false)
        for at in media.indices.dropFirst() { project.add(clip(at), take(at)) }

        // The rest of each clip is only put away: trimming a scene can bring it back.
        var scenes: [Scene] = [], shown: [Span] = []
        for (at, clip) in project.clips.enumerated() {
            let part = part(at), here = Span(clip.start + part.start, clip.start + part.end)
            let words = project.take.words.filter { $0.start >= clip.start - 0.001 && $0.end <= clip.end + 0.001 }
            for word in words { project.edits.keep[word.id] = (word.start + word.end) / 2 > here.start && (word.start + word.end) / 2 < here.end }
            if let first = words.first, let last = words.last { scenes.append(Scene(first.id, last.id)) }
            shown.append(here)
        }
        project.edits.scenes = scenes
        project.template = self
        project.beat = keepsBeat ? beat : nil
        project.mutesClips = !sound
        project.look.style = .off
        project.finish.shape = wide ? .wide : .tall

        for (line, text, from, places) in said(texts, places: shown.count, wide: wide) {
            var overlay = Overlay(kind: .text, text: text, size: line.back == .photo ? line.size : Self.fit(text, line, wide: wide), start: shown[from].start)
            (overlay.y, overlay.face, overlay.color, overlay.back, overlay.motion) = (line.y, line.face, line.color, line.back, line.motion)
            overlay.length = shown[from..<min(shown.count, from + places)].reduce(0) { $0 + $1.length }
            overlay.hold = places == 1 ? .clip : .all
            overlay.delay = line.delay
            project.overlays.append(overlay)
        }
        return project
    }

    /// The largest size, up to the design's own, at which no word breaks and the text keeps to its place.
    static func fit(_ text: String, _ line: Line, wide: Bool = false) -> Double {
        func measure(_ text: String, _ points: Double, _ room: Double) -> CGSize {
            let text = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CaptionPainter.font(points, line.face)])
            return CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(text), CFRange(), nil, CGSize(width: room, height: 1e5), nil)
        }
        func reach(_ points: Double, _ room: Double) -> Double {
            let text = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CaptionPainter.font(points, line.face)])
            return CaptionPainter.reach(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: room, height: 1e5), transform: nil), nil))
        }
        let longest = text.split(whereSeparator: \.isWhitespace).map(String.init).max { measure($0, 100, 1e5).width < measure($1, 100, 1e5).width } ?? text
        var size = line.size
        // The short side is 1000, and the long one 1778.
        let across = wide ? 1600.0 : 900, down = wide ? 1000.0 : 1778
        while size > 0.03, measure(longest, size * 1000, 1e5).width > across - 40 || measure(text, size * 1000, across).height > line.tall * down
                || reach(size * 1000, across) > (wide ? 889 : 500) - 16 { size *= 0.94 } // a script "j" must not swing out of the picture
        return size
    }
}


extension Project {
    /// A template's words stand together near the top of a tall video. The other shapes lack the height for that,
    /// so there they go to both edges, with the prints between them. Words someone has moved stay put.
    mutating func placeTemplateWords(from old: Finish.Shape) {
        guard let template, (old == .tall) != (finish.shape == .tall) else { return }
        func same(_ a: Double, _ b: Double?) -> Bool { b.map { abs(a - $0) < 0.0001 } ?? false }
        for at in overlays.indices where overlays[at].hold != nil {
            let y = overlays[at].y
            if finish.shape == .tall {
                if let home = overlays[at].home, template.lines.contains(where: { same($0.y, home) && same(y, $0.elsewhere) }) { overlays[at].y = home }
                overlays[at].home = nil
            } else if let there = template.lines.first(where: { $0.elsewhere != nil && same($0.y, y) })?.elsewhere {
                (overlays[at].y, overlays[at].home) = (there, y)
            }
        }
    }
}

extension Template {
    /// Match the longest places first. Repeated pictures share a source, so it
    /// must fit the longest appearance. Unused candidates remain available.
    public func arrangement(_ texts: [String], candidates: [(duration: Double?, aspect: Double)], beat: Beat? = nil) -> [Int] {
        guard !candidates.isEmpty else { return [] }
        let places = pictures(texts)
        let count = min(room(texts), candidates.count)
        guard count > 0 else { return Array(candidates.indices) }
        var needs = Array(repeating: 0.0, count: count)
        for (place, slot) in zip(places, slots(texts, beat: beat)) {
            let i = place % count
            needs[i] = max(needs[i], slot.length)
        }
        var unused = Array(candidates.indices)
        var chosen = Array(repeating: 0, count: count)
        for i in needs.indices.sorted(by: { needs[$0] > needs[$1] }) {
            func score(_ index: Int) -> Double {
                let media = candidates[index]
                let missing = max(0, needs[i] - (media.duration ?? needs[i]))
                let crop = abs(log(max(0.01, media.aspect) / (9.0 / 16.0)))
                return missing * 10 + crop
            }
            guard let best = unused.min(by: { score($0) < score($1) }) else { break }
            chosen[i] = best
            unused.removeAll { $0 == best }
        }
        return chosen + unused
    }
}
