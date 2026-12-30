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
            } else if mood == .calm {
                CalmBeaver(height: height)
            } else {
                ZStack {
                    layer(mood.rawValue)
                    layer("FilmLeft"); layer("FilmRight")
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// At rest his eyes follow the pointer, and a tap or click gets one slow blink. Nothing else moves.
private struct CalmBeaver: View {
    let height: Double
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @State private var look = CGSize.zero
    @State private var lid = 0.0
    @State private var blinking: Task<Void, Never>?

    private var ink: Color { scheme == .dark ? Color(red: 0.047, green: 0.043, blue: 0.039) : Color(red: 0.071, green: 0.063, blue: 0.055) }
    private var white: Color { scheme == .dark ? Color(red: 0.965, green: 0.910, blue: 0.812) : Color(red: 0.965, green: 0.918, blue: 0.835) }

    var body: some View {
        let unit = height / 306
        layer("BeaverFace").frame(width: 492 * unit, height: height)
            .overlay { eye(unit, left: true); eye(unit, left: false) }
            .background { if !still { PointerWatch { follow($0) } } }
            .contentShape(.rect)
            .onTapGesture { blink() }
            .onDisappear { blinking?.cancel(); lid = 0 }
    }

    /// Places are in the drawing's units, from its top left corner.
    private func eye(_ unit: Double, left: Bool) -> some View {
        ZStack {
            Circle().fill(ink).frame(width: 30 * unit, height: 30 * unit)
                .overlay { Circle().fill(white).frame(width: 10 * unit, height: 10 * unit).offset(x: (left ? 6 : -6) * unit, y: -6 * unit) }
                .offset(x: look.width * unit, y: look.height * unit)
            Rectangle().fill(ink).frame(width: 62 * unit, height: 56 * unit).offset(y: (lid - 1) * 56 * unit)
        }
        .frame(width: 62 * unit, height: 56 * unit).clipped()
        .position(x: (left ? 189 : 303) * unit, y: 114 * unit)
        .allowsHitTesting(false)
    }

    private func follow(_ away: CGSize?) {
        var next = CGSize.zero
        if let away {
            let far = max(1, hypot(away.width, away.height)), pull = min(1, far / 160)
            next = CGSize(width: away.width / far * 8 * pull, height: away.height / far * 6 * pull)
        }
        guard hypot(next.width - look.width, next.height - look.height) > 0.4 else { return }
        withAnimation(.easeOut(duration: 0.3)) { look = next }
    }

    private func blink() {
        guard !still, blinking == nil else { return }
        blinking = Task {
            withAnimation(.easeInOut(duration: 0.28)) { lid = 1 }
            try? await Task.sleep(for: .seconds(0.42))
            withAnimation(.easeInOut(duration: 0.4)) { lid = 0 }
            try? await Task.sleep(for: .seconds(0.4))
            blinking = nil
        }
    }
}

/// Says how far the pointer is from the middle of this view, anywhere in the window. Nil once it has left. Touches never count.
private struct PointerWatch: UIViewRepresentable {
    let moved: (CGSize?) -> Void

    func makeUIView(context: Context) -> Spot { let spot = Spot(); spot.isUserInteractionEnabled = false; spot.moved = moved; return spot }
    func updateUIView(_ spot: Spot, context: Context) { spot.moved = moved }

    final class Spot: UIView, UIGestureRecognizerDelegate {
        var moved: ((CGSize?) -> Void)?
        private lazy var hover: UIHoverGestureRecognizer = {
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(change))
            hover.delegate = self
            hover.cancelsTouchesInView = false
            return hover
        }()

        override func willMove(toWindow next: UIWindow?) {
            window?.removeGestureRecognizer(hover)
            next?.addGestureRecognizer(hover)
        }

        @objc private func change() {
            guard hover.state == .began || hover.state == .changed else { moved?(nil); return }
            let at = hover.location(in: self)
            moved?(CGSize(width: at.x - bounds.midX, height: at.y - bounds.midY))
        }

        func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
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
        frame = nil // the clip ends on the resting pose, and his eyes take over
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

/// Two slow breaths with the beaver, then he chews some film and sways. Fifteen seconds, nothing to win and nothing to keep up.
struct BreatherView: View {
    enum Part: Equatable {
        case into, out, dance, over
        var words: String { switch self { case .into: "Breathe in"; case .out: "And slowly out"; case .dance: "Now shake it off"; case .over: "Better?" } }
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var part = Part.out
    @State private var round = 0
    @State private var began = Date.now

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(Color.brassSoft).frame(width: 230, height: 230).scaleEffect(still ? 1 : part == .into ? 1.12 : 0.82)
                if part == .dance, !still {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { now in
                        let time = now.date.timeIntervalSince(began)
                        Bite(at: time * 1.7, unit: 130 / 306).frame(height: 130)
                            .rotationEffect(.degrees(7 * sin(time * 5.2)), anchor: .bottom).offset(x: 14 * sin(time * 2.6), y: -7 * abs(sin(time * 5.2)))
                    }
                } else { Beaver(mood: .calm, height: 130).scaleEffect(still ? 1 : part == .into ? 1.08 : 0.96) }
            }
            .frame(height: 260).accessibilityHidden(true)
            Text(part.words).font(.display(.title)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                .id(part).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.2)), removal: .opacity.animation(.easeIn(duration: 0.2))))
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if part == .over { Button("Once more") { round += 1 }.plainButton() }
                Button("Done") { dismiss() }.plainButton()
            }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).backdrop()
        .task(id: round) {
            part = .out
            try? await Task.sleep(for: .seconds(0.5))
            for _ in 0..<2 { await go(.into, 2.4); await go(.out, 2.6) }
            began = .now
            await go(.dance, 4.5)
            await go(.over, 0)
        }
    }

    private func go(_ next: Part, _ seconds: Double) async {
        guard !Task.isCancelled else { return }
        withAnimation(still ? nil : .easeInOut(duration: next == .dance || next == .over ? 0.3 : seconds)) { part = next }
        Spoken.say(next.words)
        try? await Task.sleep(for: .seconds(seconds))
    }
}
