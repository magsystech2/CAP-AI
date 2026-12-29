import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import KeelCore

@Suite struct Apart {
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])
    private static let talk = "today I want to show you three quick tips for cutting your videos at home without any effort at all so stay until the end because the last one is my favorite"

    /// The pixels something really takes: its letters, or the whole of its box.
    private func taken(_ image: CIImage?, box: Bool, in size: CGSize) -> [Bool] {
        let image = image?.transformed(by: CGAffineTransform(scaleX: 1.0 / 6, y: 1.0 / 6)), wide = Int(size.width / 6), tall = Int(size.height / 6)
        var bytes = [UInt8](repeating: 0, count: wide * tall * 4), out = [Bool](repeating: false, count: wide * tall)
        guard let image else { return out }
        Self.context.render(image, toBitmap: &bytes, rowBytes: wide * 4, bounds: CGRect(x: 0, y: 0, width: wide, height: tall), format: .RGBA8, colorSpace: nil)
        bytes.withUnsafeBufferPointer { bytes in for at in out.indices { out[at] = box ? bytes[at * 4 + 3] > 128 : bytes[at * 4] > 128 } }
        return out
    }

    /// Everything that covers something else at some moment, by its text.
    private func clashes(_ p: Project) -> [String] {
        let size = p.picture, painter = CaptionPainter(p, plan: p.plan, folder: .temporaryDirectory)
        var things = painter.layers.map { layer in
            (layer.overlay.text, layer.start, layer.end, taken(painter.image(layer.overlay, size: size), box: layer.overlay.kind == .text && [.dark, .light].contains(layer.overlay.back), in: size))
        }
        let titles = things.count
        for caption in painter.captions { things.append((caption.text, caption.start, caption.end, taken(painter.draw(caption, word: 0, size: size), box: painter.look.style == .block, in: size))) }
        var out: [String] = []
        for (at, one) in things.prefix(titles).enumerated() {
            for other in things.dropFirst(at + 1) where one.1 < other.2 - 0.001 && one.2 > other.1 + 0.001 {
                var both = 0
                for pixel in one.3.indices where one.3[pixel] && other.3[pixel] { both += 1 }
                if both > 2 { out.append("\(one.0) × \(other.0): \(both)") }
            }
        }
        return out
    }

    private func edited(_ p: Project, _ edit: (inout Project) -> Void) -> Project {
        var next = p
        edit(&next)
        next.setApart(since: p)
        return next
    }

    private func talking(_ line: String = talk) -> Project { edited(project(line)) { $0.look.style = .off } }

    @Test(arguments: Finish.Shape.allCases) func titlesCoverNeitherEachOtherNorTheCaptions(_ shape: Finish.Shape) {
        let long = "How I cut my editing time in half with one small habit", cards: [(TitleCard, TitleCard)] = [(.hook, .hook), (.lower, .lower), (.step, .lower), (.number, .lower), (.hook, .number)]
        for place in [nil] + CaptionLook.Place.allCases.map(Optional.some) {
            for (first, second) in cards {
                var p = talking()
                p.finish.shape = shape
                if let place { (p.look.style, p.look.place) = (first == .hook ? .block : .clean, place) }
                for (card, text) in [(first, long), (second, "Three quick tips")] {
                    p = edited(p) { $0.overlays.append(card.make(card == .number ? "87%" : text, at: 0, face: .clean)) }
                }
                #expect(clashes(p).isEmpty, "\(shape), captions \(place.map(\.rawValue) ?? "off"), \(first), \(second): \(clashes(p))")
            }
        }
    }

    @Test func newLinesGoBelowTheOnesBefore() {
        var p = talking()
        for _ in 1...8 { p = edited(p) { $0.overlays.append(Overlay(kind: .text, text: "Your text", size: 0.09, start: 0)) } }
        let heights = p.overlays.map(\.y)
        #expect(heights[0] == 0.2 && heights[1] > 0.27 && heights[1] < 0.31 && heights[2] > heights[1] && heights[3] > heights[2])
        #expect(clashes(p).isEmpty)
        // Beside it is clear of it too.
        let aside = edited(p) { p in p.overlays = [p.overlays[0]]; p.overlays[0].x = 0.1; p.overlays[0].text = "Hi" }
        #expect(edited(aside) { $0.overlays.append(Overlay(kind: .text, text: "Here", size: 0.09, start: 0)) }.overlays[1].y == 0.2)
    }

    @Test func textThatGrowsMovesNoFurtherThanItHasTo() {
        var p = talking()
        for text in ["First", "Second"] { p = edited(p) { $0.overlays.append(Overlay(kind: .text, text: text, size: 0.09, start: 0)) } }
        let had = p.overlays.map(\.y)
        let below = edited(p) { $0.overlays[1].text = "Second, and now it says so much more than that" }
        #expect(below.overlays[0].y == had[0] && below.overlays[1].y > had[1] && clashes(below).isEmpty)
        let above = edited(p) { $0.overlays[0].text = "First, and this one needs two lines" }
        #expect(above.overlays[0].y < had[0] && above.overlays[1].y == had[1] && clashes(above).isEmpty)
        let bigger = edited(p) { $0.overlays[1].size = 0.16 }
        #expect(bigger.overlays[0].y == had[0] && bigger.overlays[1].y > had[1] && clashes(bigger).isEmpty)
    }

    @Test func whatSomeonePutsOnTopStaysThere() {
        var p = talking()
        for text in ["First", "Second"] { p = edited(p) { $0.overlays.append(Overlay(kind: .text, text: text, size: 0.09, start: 0)) } }
        p = edited(p) { $0.overlays[1].y = 0.21 }
        #expect(p.overlays.map(\.y) == [0.2, 0.21])
        // Later changes leave them alone, as they covered each other before.
        p = edited(p) { $0.overlays[0].text = "First one"; $0.look.style = .clean }
        #expect(p.overlays.map(\.y) == [0.2, 0.21])
    }

    @Test func aCutThatBringsTheNextOneCloserEndsTheFirst() {
        var p = talking(Self.talk + " " + Self.talk)
        p.overlays = [0.0, 3, 6].map { Overlay(kind: .text, text: "At \($0)", size: 0.09, start: $0) }
        func cut(_ ids: ClosedRange<Int>) -> Project { edited(p) { for id in ids { $0.edits.keep[id] = false } } }
        let less = p.plan.length - cut(4...5).plan.length
        #expect(clashes(p).isEmpty && less > 0.3)
        let short = cut(4...5)
        #expect(short.overlays.map(\.y) == [0.2, 0.2, 0.2] && abs(short.overlays[0].length - (3 - less)) < 0.06 && short.overlays[1].length == 3)
        #expect(clashes(short).isEmpty)
        // With hardly any time left for the first, it makes room instead.
        let apart = cut(1...8)
        #expect(Set(apart.overlays.map(\.y)).count == 2 && apart.overlays.allSatisfy { $0.length == 3 } && clashes(apart).isEmpty)
        // A longer time that someone chose stays.
        let chosen = edited(p) { $0.time($0.overlays[0].id, length: 5) }
        #expect(chosen.overlays[0].length == 5 && chosen.overlays[0].y != 0.2 && clashes(chosen).isEmpty)
    }

    @Test func captionsAndAnotherShapeFindRoom() {
        let p = edited(talking()) { $0.overlays.append(TitleCard.lower.make("Sunny, my first dog", at: 0, face: .clean)) }
        #expect(p.overlays[0].y == 0.7)
        let captioned = edited(p) { $0.look.style = .pop }
        #expect(captioned.overlays[0].y < 0.7 && captioned.overlays[0].y > 0.5 && clashes(captioned).isEmpty)
        var two = p
        for _ in 1...2 { two = edited(two) { $0.overlays.append(TitleCard.hook.make("Three quick tips", at: 0, face: .clean)) } }
        let wide = edited(two) { $0.finish.shape = .wide }
        #expect(clashes(two).isEmpty && wide.overlays[1...].map(\.y) != two.overlays[1...].map(\.y) && clashes(wide).isEmpty)
    }

    @Test func anAnimationIsOverWhenItSaysSo() {
        let size = CGSize(width: 101, height: 180), black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        func picture(_ painter: CaptionPainter, _ time: Double) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 101 * 180 * 4)
            Self.context.render(painter.paint(black, at: time, size: size), toBitmap: &bytes, rowBytes: 101 * 4, bounds: black.extent, format: .RGBA8, colorSpace: nil)
            return bytes
        }
        for (kind, text) in [(Overlay.Kind.text, "One word after another"), (.sticker, "★")] {
            for motion in Motion.allCases {
                for length in [0.6, 3, 9] {
                    var p = talking()
                    var one = Overlay(kind: kind, text: text, size: 0.12, start: 0.6)
                    (one.motion, one.length) = (motion, length)
                    p.overlays = [one]
                    let span = p.shown(one, in: p.plan)!, arrival = one.arrival(span.length), part = span.entrance(arrival), painter = CaptionPainter(p, plan: p.plan, folder: .temporaryDirectory)
                    let there = picture(painter, span.start + arrival + 0.001)
                    #expect(there == picture(painter, part.end) && part.start == span.start && part.end < span.end && part.end >= span.start + arrival, "\(kind) \(motion) \(length): \(span), \(arrival), \(part)")
                    #expect((picture(painter, span.start + arrival * 0.3) == there) == (motion == .none), "\(kind) \(motion) \(length)")
                }
            }
        }
    }
}
