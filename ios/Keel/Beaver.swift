import ImageIO
import SwiftUI

/// The beaver from the app icon: waiting on an empty page, slicing film while a video is cut, pleased when it's done.
struct Beaver: View {
    enum Mood: String { case calm = "BeaverCalm", cutting = "BeaverCut", happy = "BeaverHappy" }
    let mood: Mood
    var height = 120.0
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var apart = false

    var body: some View {
        ZStack {
            layer(mood.rawValue).offset(y: apart ? height * 0.03 : 0)
            if mood != .calm {
                layer("FilmLeft").offset(x: apart ? -height * 0.07 : 0)
                layer("FilmRight").offset(x: apart ? height * 0.07 : 0)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .task {
            guard mood == .cutting, !still else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.9))
                if Task.isCancelled { return }
                withAnimation(.spring(duration: 0.5, bounce: 0.25)) { apart.toggle() }
            }
        }
    }

    private func layer(_ name: String) -> some View { Image(name).resizable().scaledToFit() }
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
