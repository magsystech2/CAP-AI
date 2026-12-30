import CoreImage
import CoreText
import Foundation

public struct CaptionLook: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Identifiable, Sendable { case off, clean, block, pop; public var id: Self { self } }
    public enum Place: String, Codable, CaseIterable, Identifiable, Sendable { case top, middle, bottom; public var id: Self { self } }
    public enum Size: String, Codable, CaseIterable, Identifiable, Sendable { case small, medium, large; public var id: Self { self } }
    public var motion = Motion.none
    public var style = Style.clean
    public var place = Place.bottom
    public var size = Size.medium
    /// The color of the word being said in the Pop style.
    public var accent = Accent.gold
    public var perLine = 5
    public var capitals = false
    public var face = Face.clean
    public init() {}

    /// How tall the letters are, as a share of the picture's short side.
    var share: Double { size == .small ? 0.055 : size == .medium ? 0.07 : 0.088 }
    /// The middle of the captions, as a share from the top. At the bottom it's clear of the words that TikTok, Reels and Shorts write there.
    var middle: Double { place == .top ? 0.18 : place == .middle ? 0.5 : 0.73 }

    public enum Accent: String, Codable, CaseIterable, Identifiable, Sendable {
        case gold, green, pink, blue
        public var id: Self { self }
        public var rgb: (Double, Double, Double) {
            switch self { case .gold: (1, 0.8, 0.36); case .green: (0.45, 0.95, 0.5); case .pink: (1, 0.55, 0.75); case .blue: (0.5, 0.8, 1) }
        }
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        style = try box.decodeIfPresent(Style.self, forKey: .style) ?? .clean
        place = try box.decodeIfPresent(Place.self, forKey: .place) ?? .bottom
        size = try box.decodeIfPresent(Size.self, forKey: .size) ?? .medium
        accent = try box.decodeIfPresent(Accent.self, forKey: .accent) ?? .gold
        perLine = try box.decodeIfPresent(Int.self, forKey: .perLine) ?? 5
        capitals = try box.decodeIfPresent(Bool.self, forKey: .capitals) ?? false
        motion = try box.decodeIfPresent(Motion.self, forKey: .motion) ?? .none
        face = try box.decodeIfPresent(Face.self, forKey: .face) ?? .clean
    }
}

/// Draws captions, text and stickers onto frames. Preview and export share it, so they always match.
public final class CaptionPainter: @unchecked Sendable {
    /// Captions that show for less than this come in without their animation.
    public static let shortest = 0.45
    /// The last ones stay to the end. They are also in the very last picture, where the playhead rests after playing it all.
    struct Layer { var overlay: Overlay; var start: Double; var end: Double; var last: Bool }
    let captions: [Caption]
    let look: CaptionLook
    let layers: [Layer]
    private let folder: URL
    private let lock = NSLock()
    private var cache: [String: CIImage] = [:]

    public init(_ project: Project, plan: CutPlan, folder: URL) {
        look = project.look
        captions = look.style == .off ? [] : project.captions(plan)
        layers = project.overlays.compactMap { overlay in project.shown(overlay, in: plan).map { Layer(overlay: overlay, start: $0.start, end: $0.end, last: plan.shows($0, at: plan.length)) } }
        self.folder = folder
    }

    /// The original plays bare, so the comparison is honest.
    public convenience init() { self.init(folder: URL.temporaryDirectory) }
    private init(folder: URL) { (captions, look, layers, self.folder) = ([], CaptionLook(), [], folder) }

    func paint(_ frame: CIImage, at time: Double, size: CGSize) -> CIImage {
        var out = frame
        for layer in layers where time >= layer.start - 0.001 && (time < layer.end || layer.last) {
            let overlay = layer.overlay
            if overlay.kind == .text, overlay.back == .photo || overlay.motion == .words {
                let (count, each) = overlay.pace(layer.end - layer.start)
                let place = (time - layer.start) / max(0.01, each), number = overlay.motion == .words ? min(count, Int(place) + 1) : count
                guard number > 0, let now = image(overlay, words: number, size: size) else { continue }
                // The very first word is there from the first frame, which is also the cover people see.
                let fresh = overlay.motion == .words && number == Int(place) + 1 && (number > 1 || layer.start > 0) ? min(1, (place - Double(number - 1)) * each / 0.12) : 1
                let off = min(1, (layer.end - time) / Motion.quick(layer.end - layer.start))
                var words = Self.clear(now, fresh)
                if number > 1, fresh < 1, let old = image(overlay, words: number - 1, size: size) { words = words.composited(over: old) }
                if overlay.back == .photo {
                    let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
                    // Dark photos are lifted inside the letters, or the words would sink into the black.
                    let lit = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.2)).cropped(to: black.extent).composited(over: out.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.75]))
                    let cut = lit.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: black, kCIInputMaskImageKey: words])
                    // At the end the black goes and the whole picture is there.
                    out = Self.clear(cut, off).composited(over: out).cropped(to: CGRect(origin: .zero, size: size))
                } else { out = Self.clear(words, off).composited(over: out) }
                continue
            }
            if let image = image(layer.overlay, size: size) { out = Self.move(image, motion: layer.overlay.motion, start: layer.start, end: layer.end, at: time, size: size).composited(over: out) }
        }
        if let caption = caption(at: time, size: size) { out = caption.composited(over: out) }
        return out
    }

    private static func clear(_ image: CIImage, _ alpha: Double) -> CIImage {
        alpha >= 1 ? image : image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, alpha))])
    }

    private static func move(_ image: CIImage, motion: Motion, start: Double, end: Double, at time: Double, size: CGSize) -> CIImage {
        guard motion != .none else { return image }
        func ease(_ share: Double) -> Double { let x = min(1, max(0, share)); return 1 - (1 - x) * (1 - x) }
        let quick = Motion.quick(end - start)
        let on = ease((time - start + 0.02) / quick), off = ease((end - time) / quick)
        var out = image
        let x = image.extent.midX, y = image.extent.midY
        switch motion {
        case .pop:
            // Overshoots a little, then settles.
            let scale = on < 1 ? max(0.05, 1.12 * on) : 1 + 0.12 * max(0, 1 - (time - start - quick) / 0.12)
            out = out.transformed(by: CGAffineTransform(translationX: -x, y: -y).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: x, y: y)))
        case .rise: out = out.transformed(by: CGAffineTransform(translationX: 0, y: -(1 - on) * size.height * 0.05))
        case .fade, .none, .words: break
        }
        let alpha = min(on, off)
        return alpha >= 1 ? out : out.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
    }

    private func cached(_ key: String, _ make: () -> CIImage?) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[key] { return hit }
        guard let made = make() else { return nil }
        if cache.count > 24 { cache.removeAll() }
        cache[key] = made
        return made
    }

    private func caption(at time: Double, size: CGSize) -> CIImage? {
        guard let index = captions.firstIndex(where: { time >= $0.start - 0.001 && time < $0.end }) else { return nil }
        let caption = captions[index]
        let word = look.style == .pop ? max(0, caption.parts.lastIndex { time >= $0.start - 0.001 } ?? 0) : 0
        let image = cached("caption \(index) \(word)") { draw(caption, word: word, size: size) }
        guard let image, look.motion != .none, caption.end - caption.start >= Self.shortest else { return image }
        return Self.move(image, motion: look.motion, start: caption.start, end: caption.end, at: time, size: size)
    }

    func image(_ overlay: Overlay, size: CGSize) -> CIImage? {
        image(overlay, words: nil, size: size)
    }

    /// The room some text, a sticker or a photo takes in a picture of this size, from the top left. Only measured, so it can be asked for all the time.
    public static func room(of overlay: Overlay, in size: CGSize) -> CGRect {
        let box = CaptionPainter().box(overlay, in: size)
        return CGRect(x: overlay.x * size.width - box.width / 2, y: overlay.y * size.height - box.height / 2, width: box.width, height: box.height)
    }

    /// The room something takes in a picture of this size, with what stands round its letters. Only measured, not drawn.
    func box(_ overlay: Overlay, in size: CGSize) -> CGSize {
        let points = overlay.size * min(size.width, size.height)
        if overlay.kind == .photo { return CGSize(width: points, height: points) }
        if overlay.kind == .text, overlay.back == .photo { return image(overlay, size: size)?.extent.size ?? .zero }
        return overlay.text.isEmpty ? .zero : Self.lines(Self.text(overlay, points), points: points, widest: size.width * 0.9).box
    }
    func box(_ caption: Caption, in size: CGSize) -> CGSize {
        let points = min(size.width, size.height) * look.share
        return Self.lines(text(caption, word: 0, points), points: points, widest: size.width * 0.78).box
    }

    /// Where text, a sticker or a photo stands in a picture of this size, from the top left, with the room round it.
    public static func frame(of overlay: Overlay, in size: CGSize, folder: URL) -> CGRect? {
        guard let box = CaptionPainter(folder: folder).image(overlay, size: size)?.extent else { return nil }
        return CGRect(x: box.minX, y: size.height - box.maxY, width: box.width, height: box.height)
    }

    /// With a number, only that many words are drawn, each in its final place.
    private func image(_ overlay: Overlay, words: Int?, size: CGSize) -> CIImage? {
        cached("overlay \(overlay.id) \(words ?? -1)") {
            let short = min(size.width, size.height)
            let middle = CGPoint(x: overlay.x * size.width, y: (1 - overlay.y) * size.height)
            if overlay.kind == .photo {
                guard let file = overlay.file, let photo = CIImage(contentsOf: folder.appending(path: file), options: [.applyOrientationProperty: true]) else { return nil }
                let scale = overlay.size * short / max(photo.extent.width, photo.extent.height)
                let small = photo.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                return small.transformed(by: CGAffineTransform(translationX: middle.x - small.extent.midX, y: middle.y - small.extent.midY))
            }
            if overlay.back == .photo, overlay.kind == .text { return Self.letters(overlay, words: words, size: size) }
            let points = overlay.size * short
            return Self.render(Self.text(overlay, points), points: points, back: overlay.kind == .sticker ? .shadow : overlay.back, widest: size.width * 0.9, middle: middle, shown: words.flatMap { Self.end(of: $0, in: overlay.text) })
        }
    }

    private static func text(_ overlay: Overlay, _ points: Double) -> NSMutableAttributedString {
        NSMutableAttributedString(string: overlay.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font(points, overlay.face),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: overlay.color.rgb.0, green: overlay.color.rgb.1, blue: overlay.color.rgb.2, alpha: 1),
        ])
    }

    /// Every typeface is looked up once and then copied to size. On the Mac each lookup waits for a system service, which once left one unanswered.
    private nonisolated(unsafe) static let faces: [Face: CTFont] = [
        .rounded: "ArialRoundedMTBold", .serif: "Georgia-Bold", .poster: "AvenirNextCondensed-Heavy", .script: "SnellRoundhand-Black", .typed: "Courier-Bold",
    ].mapValues { CTFontCreateWithName($0 as CFString, 12, nil) }

    static func font(_ points: Double, _ face: Face) -> CTFont {
        guard let found = faces[face] else { return CTFontCreateUIFontForLanguage(.emphasizedSystem, points, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, points, nil) }
        return CTFontCreateCopyWithAttributes(found, points * (face == .poster ? 1.1 : face == .script ? 1.15 : 1), nil, nil)
    }

    func draw(_ caption: Caption, word: Int, size: CGSize) -> CIImage? {
        let points = min(size.width, size.height) * look.share
        // Clear of the buttons that TikTok, Reels and Shorts draw down the right side.
        return Self.render(text(caption, word: word, points), points: points, back: look.style == .block ? .dark : .shadow, widest: size.width * 0.78, middle: CGPoint(x: size.width / 2, y: size.height * (1 - look.middle)))
    }

    private func text(_ caption: Caption, word: Int, _ points: Double) -> NSMutableAttributedString {
        let base = Self.font(points, look.face), rgb = look.accent.rgb
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), gold = CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        let text = NSMutableAttributedString()
        for (index, part) in caption.parts.enumerated() {
            text.append(NSAttributedString(string: caption.gap(index) + part.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): base,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): look.style == .pop && index == word ? gold : white,
            ]))
        }
        return text
    }

    private static func render(_ text: NSMutableAttributedString, points: Double, back: Back, widest: Double, middle: CGPoint, shown: Int? = nil) -> CIImage? {
        guard text.length > 0 else { return nil }
        let shown = NSRange(location: 0, length: min(text.length, shown ?? text.length)), hidden = NSRange(location: shown.length, length: text.length - shown.length)
        if hidden.length > 0 { text.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: CGColor(gray: 0, alpha: 0), range: hidden) }
        let lines = lines(text, points: points, widest: widest), (frame, area, box, pad) = (lines.frame, lines.area, lines.box, lines.area.minX)
        guard let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if back == .dark || back == .light {
            context.setFillColor(back == .dark ? CGColor(srgbRed: 0.11, green: 0.1, blue: 0.08, alpha: 0.88) : CGColor(gray: 1, alpha: 0.95))
            context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: CGSize(width: Int(box.width), height: Int(box.height))),
                                   cornerWidth: pad * 0.6, cornerHeight: pad * 0.6, transform: nil))
            context.fillPath()
        } else if back == .shadow {
            context.setShadow(offset: CGSize(width: 0, height: -points * 0.03), blur: points * 0.22, color: CGColor(gray: 0, alpha: 0.95))
        }
        context.translateBy(x: lines.spill, y: 0)
        if back == .outline {
            // The same letters drawn fat and black, then the real ones on top.
            let edge = NSMutableAttributedString(attributedString: text), all = shown
            edge.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: CGColor(gray: 0, alpha: 1), range: all)
            edge.addAttribute(NSAttributedString.Key(kCTStrokeColorAttributeName as String), value: CGColor(gray: 0, alpha: 1), range: all)
            edge.addAttribute(NSAttributedString.Key(kCTStrokeWidthAttributeName as String), value: -18, range: all)
            context.setLineJoin(.round)
            CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(edge), CFRange(), CGPath(rect: area, transform: nil), nil), context)
        }
        CTFrameDraw(frame, context)
        if back == .shadow { CTFrameDraw(frame, context) } // a second pass firms up the shadow on bright video
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image).transformed(by: CGAffineTransform(
            translationX: (middle.x - box.width / 2).rounded(), y: (middle.y - box.height / 2).rounded()))
    }

    /// Text broken into lines, centered, and the room they need with what stands round the letters.
    private static func lines(_ text: NSMutableAttributedString, points: Double, widest: Double) -> (frame: CTFrame, area: CGRect, spill: Double, box: CGSize) {
        var align = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &align) {
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: $0)], 1)
        }
        text.addAttribute(NSAttributedString.Key(kCTParagraphStyleAttributeName as String), value: paragraph, range: NSRange(location: 0, length: text.length))
        let setter = CTFramesetterCreateWithAttributedString(text)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: widest, height: 10000), nil)
        let pad = points * 0.45
        let area = CGRect(x: pad, y: pad, width: ceil(fit.width), height: ceil(fit.height))
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: area, transform: nil), nil)
        // A script "j" swings out past its own room. The picture grows on both sides for it, so the words stay where they were.
        let spill = max(0, (reach(frame) + points * 0.25 - area.width / 2 - pad).rounded(.up))
        return (frame, area, spill, CGSize(width: area.width + (pad + spill) * 2, height: area.height + pad * 2))
    }

    /// How far the letters go from the middle of their line, on the side they go furthest.
    static func reach(_ frame: CTFrame) -> Double {
        (CTFrameGetLines(frame) as? [CTLine] ?? []).map { line in
            let half = (CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)) / 2, ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            return ink.isEmpty || ink.isInfinite ? half : max(half - ink.minX, ink.maxX - half)
        }.max() ?? 0
    }

    /// Where a number of words ends, counted the way attributed strings count.
    private static func end(of words: Int, in text: String) -> Int {
        var left = words, at = text.startIndex, inside = false
        while at < text.endIndex {
            if text[at].isWhitespace { if inside { left -= 1; if left == 0 { return NSRange(text.startIndex..<at, in: text).length } }; inside = false } else { inside = true }
            at = text.index(after: at)
        }
        return (text as NSString).length
    }

    /// Words stacked into a block, every row as wide as the block and stretched to fill its height.
    private static func letters(_ overlay: Overlay, words shown: Int?, size: CGSize) -> CIImage? {
        let words = overlay.text.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        // Short words share a row, so no row turns into a giant.
        let most = max(6, words.map(\.count).max() ?? 6)
        var rows: [[Int]] = []
        for (index, word) in words.enumerated() {
            if let last = rows.last, last.reduce(0, { $0 + words[$1].count + 1 }) + word.count <= most, last.contains(where: { words[$0].count < 4 }) || word.count < 4 { rows[rows.count - 1].append(index) }
            else { rows.append([index]) }
        }
        let font = font(200, overlay.face)
        /// The outlines of some words on one line. Words not said yet keep their room.
        func path(_ row: [Int], all: Bool) -> CGPath {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: row.map { words[$0] }.joined(separator: " "), attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            var limit = 0
            for (place, index) in row.enumerated() where all || index < shown ?? .max { limit += (words[index] as NSString).length + (place > 0 ? 1 : 0) }
            let out = CGMutablePath()
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count), from = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &places); CTRunGetStringIndices(run, CFRange(), &from)
                let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
                for at in 0..<count where from[at] < limit {
                    if let glyph = CTFontCreatePathForGlyph(used, glyphs[at], nil) { out.addPath(glyph, transform: CGAffineTransform(translationX: places[at].x, y: places[at].y)) }
                }
            }
            return out
        }
        let wide = min(0.94, overlay.size * 2) * size.width, gap = wide * 0.022
        let boxes = rows.map { path($0, all: true).boundingBoxOfPath }
        guard !boxes.contains(where: { $0.isEmpty || $0.isInfinite }) else { return nil }
        let natural = boxes.reduce(0) { $0 + $1.height * wide / $1.width }, room = size.height * 0.8 - gap * Double(rows.count - 1)
        let stretch = min(1.5, room / natural), tall = natural * stretch + gap * Double(rows.count - 1)
        guard let context = CGContext(data: nil, width: Int(wide.rounded(.up)), height: Int(tall.rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        var top = tall
        for (row, box) in zip(rows, boxes) {
            let x = wide / box.width, y = x * stretch
            top -= box.height * y
            var place = CGAffineTransform(a: x, b: 0, c: 0, d: y, tx: -box.minX * x, ty: top - box.minY * y)
            if let moved = path(row, all: false).copy(using: &place) { context.addPath(moved); context.fillPath() }
            top -= gap
        }
        return context.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: (overlay.x * size.width - wide / 2).rounded(), y: ((1 - overlay.y) * size.height - tall / 2).rounded())) }
    }
}
