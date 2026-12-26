import ImageIO
import SwiftUI

/// The beaver from the app icon: waiting on an empty page, slicing film while a video is cut, pleased when it's done.
struct Beaver: View {
    enum Mood: String { case calm = "BeaverCalm", cutting = "BeaverCut", happy = "BeaverHappy" }
    let mood: Mood
    var height = 120.0
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now

    var body: some View {
        Group {
            if mood == .cutting, !still {
                // 30 a second is plenty, and leaves the work to the video being cut.
                TimelineView(.animation(minimumInterval: 1 / 30)) { now in Bite(at: now.date.timeIntervalSince(start), unit: height / 306) }
            } else {
                ZStack {
                    layer(mood.rawValue)
                    if mood != .calm { layer("FilmLeft"); layer("FilmRight") }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private func layer(_ name: String) -> some View { Image(name).resizable().scaledToFit() }

/// One bite: the head lifts, the teeth snap through the film, the halves part, and the next strip comes up. Distances are in the drawing's own units.
private struct Bite: View {
    let time: Double
    let unit: Double

    init(at seconds: Double, unit: Double) {
        time = max(0, seconds).truncatingRemainder(dividingBy: 2.4)
        self.unit = unit
    }

    /// How far along a move is, easing in and out.
    private func move(_ from: Double, _ to: Double) -> Double {
        let part = min(max((time - from) / (to - from), 0), 1)
        return part * part * (3 - 2 * part)
    }

    var body: some View {
        let cut = time >= 0.66 && time < 1.85
        let head = -38 - 8 * move(0.3, 0.55) + 54 * move(0.56, 0.68) - 8 * move(0.68, 0.86) - 38 * move(1.7, 2.2)
        let apart = 26 * move(0.66, 0.86) + 30 * move(1.45, 1.85)
        let since = time - 0.66
        ZStack {
            layer("BeaverBite").offset(y: head * unit)
            if time > 0.6, time < 0.84 { layer("BeaverBlink").offset(y: head * unit) }
            if cut {
                Group {
                    layer("FilmLeft").offset(x: -apart * unit)
                    layer("FilmRight").offset(x: apart * unit)
                }
                .opacity(1 - move(1.45, 1.85))
            } else {
                let rise = time < 0.66 ? 1 : move(1.9, 2.3)
                layer("FilmWhole").offset(y: (1 - rise) * 34 * unit).opacity(rise)
            }
            layer("BeaverTeeth").offset(y: head * unit)
            if cut, since < 0.6 {
                ForEach(0..<4) { bit in
                    let side = bit % 2 == 0 ? -1.0 : 1.0, far = bit < 2 ? 1.0 : 0.55
                    RoundedRectangle(cornerRadius: 2 * unit).fill(Color(red: 0.765, green: 0.604, blue: 0.298))
                        .frame(width: 13 * unit, height: 13 * unit)
                        .rotationEffect(.degrees(side * since * 420))
                        .offset(x: side * (70 + 300 * far * since) * unit, y: (72 - 260 * since + 620 * since * since) * unit)
                        .opacity(1 - move(1.0, 1.26))
                }
            }
        }
    }
}

/// The beaver as a short see-through animation. It rests on the same pose it starts from, and stays a still picture with Reduce Motion on.
struct LivelyBeaver: View {
    enum Act: String { case hello = "beaverHello", searching = "beaverSearch", cheering = "beaverCheer" }
    let act: Act
    var height = 120.0
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @State private var frame: CGImage?

    private var clip: URL? {
        still ? nil : Bundle.main.url(forResource: act.rawValue + (scheme == .dark ? "-dark" : ""), withExtension: "heics")
    }

    var body: some View {
        Color.clear.frame(width: height, height: height)
            .overlay {
                // The clip leaves room around the head for it to bounce.
                if let frame, clip != nil { Image(decorative: frame, scale: 1).resizable().scaledToFit().frame(width: height * 1.28, height: height * 1.28) }
                else { Beaver(mood: .calm, height: height).fixedSize() }
            }
            .task(id: clip) {
                frame = nil
                if let clip { await play(clip) }
            }
            .accessibilityHidden(true)
    }

    /// 24 pictures a second. The page going away stops it.
    private func play(_ url: URL) async {
        guard let reel = Reel(url) else { return }
        repeat {
            let start = ContinuousClock.now
            for number in 0..<reel.count {
                let next = await reel.picture(number)
                guard !Task.isCancelled, let next else { return }
                frame = next
                try? await Task.sleep(until: start + .seconds(Double(number + 1) / 24))
            }
        } while act == .searching && !Task.isCancelled
    }

    /// Opens the pictures away from the main thread, ready to draw.
    private actor Reel {
        private let source: CGImageSource
        nonisolated let count: Int

        init?(_ url: URL) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            self.source = source
            count = CGImageSourceGetCount(source)
        }

        func picture(_ number: Int) -> CGImage? {
            guard let image = CGImageSourceCreateImageAtIndex(source, number, nil), let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let page = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            page.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return page.makeImage()
        }
    }
}

/// The beaver holding up its flag, just before Apple's own review request.
struct FlagBeaver: View {
    var height = 150.0
    var body: some View {
        let unit = height / 312
        Image("BeaverFlag").resizable().scaledToFit().frame(height: height)
            .overlay(alignment: .topLeading) {
                Text("Review time").font(.system(size: 37 * unit, weight: .semibold, design: .serif)).foregroundStyle(Color(red: 0.07, green: 0.063, blue: 0.055))
                    .fixedSize().rotationEffect(.degrees(2)).position(x: 468 * unit, y: 80 * unit)
            }
            .accessibilityHidden(true)
    }
}
