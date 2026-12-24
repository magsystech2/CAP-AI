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
    struct Layer { var overlay: Overlay; var start: Double; var end: Double }
    let captions: [Caption]
    let look: CaptionLook
    let layers: [Layer]
    private let folder: URL
    private let lock = NSLock()
    private var cache: [String: CIImage] = [:]

    public init(_ project: Project, plan: CutPlan, folder: URL) {
        look = project.look
        captions = look.style == .off ? [] : project.captions(plan)
        layers = project.overlays.map { overlay in
            let start = min(plan.output(at: overlay.start), max(0, plan.length - 0.5))
            return Layer(overlay: overlay, start: start, end: start + overlay.length)
        }
        self.folder = folder
    }

    /// The original plays bare, so the comparison is honest.
    public init() { (captions, look, layers, folder) = ([], CaptionLook(), [], URL.temporaryDirectory) }

    func paint(_ frame: CIImage, at time: Double, size: CGSize) -> CIImage {
        var out = frame
        for layer in layers where time >= layer.start - 0.001 && time < layer.end {
            if let image = image(layer.overlay, size: size) { out = Self.move(image, motion: layer.overlay.motion, start: layer.start, end: layer.end, at: time, size: size).composited(over: out) }
        }
        if let caption = caption(at: time, size: size) { out = caption.composited(over: out) }
        return out
    }

    private static func move(_ image: CIImage, motion: Motion, start: Double, end: Double, at time: Double, size: CGSize) -> CIImage {
        guard motion != .none else { return image }
        func ease(_ share: Double) -> Double { let x = min(1, max(0, share)); return 1 - (1 - x) * (1 - x) }
        let quick = min(0.3, (end - start) / 3)
        let on = ease((time - start + 0.02) / quick), off = ease((end - time) / quick)
        var out = image
        let x = image.extent.midX, y = image.extent.midY
        switch motion {
        case .pop:
            // Overshoots a little, then settles.
            let scale = on < 1 ? max(0.05, 1.12 * on) : 1 + 0.12 * max(0, 1 - (time - start - quick) / 0.12)
            out = out.transformed(by: CGAffineTransform(translationX: -x, y: -y).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: x, y: y)))
        case .rise: out = out.transformed(by: CGAffineTransform(translationX: 0, y: -(1 - on) * size.height * 0.05))
        case .fade, .none: break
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
        guard let image, look.motion != .none, caption.end - caption.start >= 0.45 else { return image }
        return Self.move(image, motion: look.motion, start: caption.start, end: caption.end, at: time, size: size)
    }

    private func image(_ overlay: Overlay, size: CGSize) -> CIImage? {
        cached("overlay \(overlay.id)") {
            let short = min(size.width, size.height)
            let middle = CGPoint(x: overlay.x * size.width, y: (1 - overlay.y) * size.height)
            if overlay.kind == .photo {
                guard let file = overlay.file, let photo = CIImage(contentsOf: folder.appending(path: file), options: [.applyOrientationProperty: true]) else { return nil }
                let scale = overlay.size * short / max(photo.extent.width, photo.extent.height)
                let small = photo.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                return small.transformed(by: CGAffineTransform(translationX: middle.x - small.extent.midX, y: middle.y - small.extent.midY))
            }
            let points = overlay.size * short
            let line = NSMutableAttributedString(string: overlay.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): Self.font(points, overlay.face),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: overlay.color.rgb.0, green: overlay.color.rgb.1, blue: overlay.color.rgb.2, alpha: 1),
            ])
            return Self.render(line, points: points, back: overlay.kind == .sticker ? .shadow : overlay.back, widest: size.width * 0.9, middle: middle)
        }
    }

    private static func font(_ points: Double, _ face: Face) -> CTFont {
        switch face {
        case .clean: break
        case .rounded: return CTFontCreateWithName("ArialRoundedMTBold" as CFString, points, nil)
        case .serif: return CTFontCreateWithName("Georgia-Bold" as CFString, points, nil)
        case .poster: return CTFontCreateWithName("AvenirNextCondensed-Heavy" as CFString, points * 1.1, nil)
        case .typed: return CTFontCreateWithName("Courier-Bold" as CFString, points, nil)
        }
        return CTFontCreateUIFontForLanguage(.emphasizedSystem, points, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, points, nil)
    }

    private func draw(_ caption: Caption, word: Int, size: CGSize) -> CIImage? {
        let short = min(size.width, size.height)
        let points = short * (look.size == .small ? 0.055 : look.size == .medium ? 0.07 : 0.088)
        let base = Self.font(points, look.face), rgb = look.accent.rgb
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), gold = CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        let text = NSMutableAttributedString()
        for (index, part) in caption.parts.enumerated() {
            text.append(NSAttributedString(string: caption.gap(index) + part.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): base,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): look.style == .pop && index == word ? gold : white,
            ]))
        }
        // Clear of the buttons that TikTok, Reels and Shorts draw down the right side.
        let middle = size.height * (look.place == .top ? 0.82 : look.place == .middle ? 0.5 : 0.27)
        return Self.render(text, points: points, back: look.style == .block ? .dark : .shadow, widest: size.width * 0.78, middle: CGPoint(x: size.width / 2, y: middle))
    }

    private static func render(_ text: NSMutableAttributedString, points: Double, back: Back, widest: Double, middle: CGPoint) -> CIImage? {
        guard text.length > 0 else { return nil }
        var align = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &align) {
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: $0)], 1)
        }
        text.addAttribute(NSAttributedString.Key(kCTParagraphStyleAttributeName as String), value: paragraph, range: NSRange(location: 0, length: text.length))

        let setter = CTFramesetterCreateWithAttributedString(text)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: widest, height: 10000), nil)
        let pad = points * 0.45
        let box = CGSize(width: ceil(fit.width) + pad * 2, height: ceil(fit.height) + pad * 2)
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
        let area = CGRect(x: pad, y: pad, width: ceil(fit.width), height: ceil(fit.height))
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: area, transform: nil), nil)
        if back == .outline {
            // The same letters drawn fat and black, then the real ones on top.
            let edge = NSMutableAttributedString(attributedString: text), all = NSRange(location: 0, length: text.length)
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
}
