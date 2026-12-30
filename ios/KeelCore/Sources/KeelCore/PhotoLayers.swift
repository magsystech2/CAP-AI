@preconcurrency import AVFoundation
import CoreImage
import Vision

/// One picture pulled apart, so a camera can move through it: what stands in front on its own, and the background with the place behind it painted in.
/// Finding what stands in front takes a few tenths of a second, so this is made once for each clip.
struct PhotoLayers: @unchecked Sendable {
    private let size: CGSize
    private let back: CIImage, front: CIImage?
    private let relief: Relief
    /// What the camera closes in on, in shares of the picture from the top left.
    let toward: CGPoint

    private static let space = CGColorSpace(name: CGColorSpace.itur_709)!
    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, .cacheIntermediates: false])

    /// `picture` fills the frame already. `near` says how near each cell of a `Relief` is, when the photo knows.
    init?(_ picture: CIImage, size: CGSize, near: [Float]?) {
        // A photo's film is never larger than this, so more would only take memory.
        let share = min(1, 2000 / max(size.width, size.height)), whole = CGRect(x: 0, y: 0, width: (size.width * share).rounded(), height: (size.height * share).rounded())
        let small = picture.transformed(by: CGAffineTransform(scaleX: whole.width / size.width, y: whole.height / size.height))
        guard whole.width > 1, whole.height > 1, let photo = Self.context.createCGImage(small, from: whole, format: .BGRA8, colorSpace: Self.space) else { return nil }
        self.size = size
        func layer(_ image: CIImage) -> CIImage? {
            Self.context.createCGImage(image, from: whole, format: .BGRA8, colorSpace: Self.space).map { made in
                CIImage(cgImage: made).transformed(by: CGAffineTransform(scaleX: size.width / whole.width, y: size.height / whole.height))
            }
        }
        let image = CIImage(cgImage: photo), found = Self.subjects(in: photo)
        relief = Relief(parts: found?.parts ?? [UInt8](repeating: 0, count: Relief.columns * Relief.rows), near: near)
        if let found, let front = layer(Self.cutOut(image, found.mask)),
           let back = layer(Self.soft(Self.behind(image, found.mask), whole.width * 0.0025)) {
            (self.back, self.front) = (back, front)
        } else {
            guard let back = layer(image) else { return nil }
            (self.back, front) = (back, nil)
        }
        toward = Still.faces(photo) ?? found?.middle ?? CGPoint(x: 0.5, y: 0.5)
    }

    /// The camera goes from one side to the other and comes a little closer. The subject holds still, and the rest moves by how near it is.
    /// Nil where the graphics chip can't draw it.
    func draw(_ share: Double, zoom: Double = 1) -> CIImage? {
        let ease = 0.5 - 0.5 * cos(.pi * min(1, max(0, share)))
        return seen(from: 2 * ease - 1, near: ease, closer: 1 + 0.08 * ease, zoom).map { parts in parts.front?.composited(over: parts.back) ?? parts.back }
    }

    /// One of several photos. The camera never stops: it comes in fast, slows down to look, and leaves fast. `turn` is 1 or -1, the side it goes to.
    /// The two parts come apart, so whoever stands in front can go by on their own. Past the end it goes on, for as long as the photo is still seen.
    func pass(_ share: Double, turn: Double, zoom: Double = 1) -> (back: CIImage, front: CIImage?)? {
        let half = 2 * max(0, share) - 1, way = 0.55 * half + 0.45 * half * half * half
        return seen(from: turn * way, near: way, closer: 1.04 + 0.04 * way, zoom)
    }

    /// Both parts from one place: `side` is how far to the left or right, `near` how much closer the camera came, from -1 to 1.
    private func seen(from side: Double, near: Double, closer: Double, _ zoom: Double) -> (back: CIImage, front: CIImage?)? {
        // As far in a wide picture as in a tall one.
        let reach = 0.03375 * (size.height / size.width).squareRoot(), push = 0.05, whole = CGRect(origin: .zero, size: size)
        let camera = Relief.Camera(x: reach * side, push: push * near, toward: toward)
        // Close enough that no edge shows, then slowly closer to the subject.
        func scaled(_ scale: Double, _ x: Double, _ y: Double) -> CGAffineTransform {
            CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x * size.width * (1 - scale), ty: y * size.height * (1 - scale))
        }
        let place = scaled(relief.cover(x: reach, push: push), 0.5, 0.5).concatenating(scaled(closer * max(1, zoom), toward.x, 1 - toward.y))
        guard let back = bent(back, relief.bend(front: false, camera)) else { return nil }
        guard let front else { return (back.transformed(by: place).cropped(to: whole), nil) }
        guard let moved = bent(front, relief.bend(front: true, camera)) else { return nil }
        return (back.transformed(by: place).cropped(to: whole), moved.transformed(by: place).cropped(to: whole))
    }

    // MARK: Moving the parts

    /// `image` with every place taken from where `shifts` says. Between the cells it is in between.
    private func bent(_ image: CIImage, _ shifts: Relief.Bend) -> CIImage? {
        guard let kernel = Self.kernel else { return nil }
        let columns = Relief.columns, rows = Relief.rows, map = shifts.map { SIMD4<Float>($0.x, $0.y, 0, 1) }
        let cells = CIImage(bitmapData: map.withUnsafeBytes { Data($0) }, bytesPerRow: columns * 16, size: CGSize(width: columns, height: rows), format: .RGBAf, colorSpace: nil)
        let most = shifts.reduce(SIMD2<Float>.zero) { simd_max($0, simd_abs($1)) }, x = Double(most.x) * size.width + 2, y = Double(most.y) * size.height + 2
        return kernel.apply(extent: CGRect(origin: .zero, size: size), roiCallback: { index, rect in index == 1 ? cells.extent : rect.insetBy(dx: -x, dy: -y) },
                            arguments: [image.clampedToExtent(), cells, CIVector(x: size.width, y: size.height), CIVector(x: Double(columns), y: Double(rows))])
    }

    /// Made once, the first time a clip needs it.
    private static let kernel = try? CIKernel.kernels(withMetalString: """
        #include <CoreImage/CoreImage.h>
        using namespace metal;
        static float2 shiftAt(coreimage::sampler shifts, float2 cell, float rows) { return shifts.sample(shifts.transform(float2(cell.x + 0.5, rows - cell.y - 0.5))).xy; }
        [[ stitchable ]] float4 bent(coreimage::sampler photo, coreimage::sampler shifts, float2 size, float2 cells, coreimage::destination dest) {
            float2 at = dest.coord();
            float2 cell = clamp(float2(at.x / size.x, 1.0 - at.y / size.y) * cells - 0.5, float2(0.0), cells - 1.0), low = min(floor(cell), cells - 2.0), part = cell - low;
            float2 upper = mix(shiftAt(shifts, low, cells.y), shiftAt(shifts, low + float2(1, 0), cells.y), part.x);
            float2 lower = mix(shiftAt(shifts, low + float2(0, 1), cells.y), shiftAt(shifts, low + float2(1, 1), cells.y), part.x);
            float2 shift = mix(upper, lower, part.y);
            return photo.sample(photo.transform(at + float2(shift.x, -shift.y) * size));
        }
        """).first

    // MARK: Pulling it apart

    /// People, pets and things in front: a mask, which one each cell of a `Relief` belongs to, and the middle of them all.
    private static func subjects(in photo: CGImage) -> (mask: CIImage, parts: [UInt8], middle: CGPoint)? {
        let look = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: photo)
        guard (try? handler.perform([look])) != nil, let found = look.results?.first,
              let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nil }
        let columns = Relief.columns, rows = Relief.rows, parts = cells(found.instanceMask), marked = parts.indices.filter { parts[$0] > 0 }
        // A speck, or a "subject" that is the whole picture, gives nothing to pull apart.
        guard marked.count * 1000 > parts.count * 15, marked.count * 100 < parts.count * 88, let first = marked.first, let last = marked.last else { return nil }
        // What hangs from the top edge and ends above the bottom is a building or a tree, part of the scenery.
        guard first / columns > 0 || last / columns >= rows - 4 else { return nil }
        let raw = CIImage(cvPixelBuffer: buffer)
        guard let gray = context.createCGImage(raw, from: raw.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { return nil }
        let mask = CIImage(cgImage: gray).transformed(by: CGAffineTransform(scaleX: Double(photo.width) / raw.extent.width, y: Double(photo.height) / raw.extent.height))
        let sides = marked.map { $0 % columns }, left = sides.min() ?? 0, right = sides.max() ?? 0
        return (mask, parts, CGPoint(x: Double(left + right + 1) / Double(2 * columns), y: Double(first / columns + last / columns + 1) / Double(2 * rows)))
    }

    /// The number in the middle of each cell. `labels` covers the whole picture.
    private static func cells(_ labels: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(labels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
        let columns = Relief.columns, rows = Relief.rows, width = CVPixelBufferGetWidth(labels), height = CVPixelBufferGetHeight(labels), line = CVPixelBufferGetBytesPerRow(labels)
        guard let bytes = CVPixelBufferGetBaseAddress(labels)?.assumingMemoryBound(to: UInt8.self) else { return [UInt8](repeating: 0, count: columns * rows) }
        return (0..<rows).flatMap { row in (0..<columns).map { bytes[(2 * row + 1) * height / (2 * rows) * line + (2 * $0 + 1) * width / (2 * columns)] } }
    }

    private static func cutOut(_ image: CIImage, _ mask: CIImage) -> CIImage {
        // The soft edge goes in a little, so no rim of the old background comes along.
        let sharp = CIVector(x: 1.5, y: 0, z: 0, w: 0), tight = mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": sharp, "inputGVector": CIVector(x: 0, y: 1.5, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1.5, w: 0), "inputBiasVector": CIVector(x: -0.5, y: -0.5, z: -0.5, w: 0),
        ]).applyingFilter("CIColorClamp")
        return masked(image, over: CIImage(color: .clear).cropped(to: image.extent), tight)
    }

    /// The background with the subject painted out: its colors flow in from all around. A blur of only the background's pixels,
    /// from wide to narrow, each laid over the last.
    private static func behind(_ image: CIImage, _ mask: CIImage) -> CIImage {
        let extent = image.extent, width = extent.width
        let hole = soft(mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(2, width * 0.008)]).cropped(to: extent), width * 0.003)
        let background = masked(CIImage(color: .clear).cropped(to: extent), over: image, hole)
        var filled = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: extent)
        for sigma in [0.45, 0.2, 0.09, 0.04, 0.018, 0.008] {
            // Blurred opacity drops off inside the hole. Raising it lets each narrower blur take over sooner, so the fill stays close in color.
            let layer = soft(background, width * sigma).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: sigma > 0.4 ? 40 : 2.4)])
            filled = layer.applyingFilter("CIColorClamp").cropped(to: extent).composited(over: filled)
        }
        return background.composited(over: filled).cropped(to: extent)
    }

    private static func soft(_ image: CIImage, _ sigma: Double) -> CIImage { image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: image.extent) }

    private static func masked(_ image: CIImage, over background: CIImage, _ mask: CIImage) -> CIImage {
        image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask]).cropped(to: image.extent)
    }
}

// MARK: - For one clip

extension PhotoLayers {
    /// What a set of layers was made from.
    private struct Source {
        var file: URL; var size: CGSize; var focus: CGPoint; var whole: Bool, mirror: Bool; var hidden: Int
        var name: NSString { "\(file.path) \(size) \(focus) \(whole) \(mirror) \(hidden)" as NSString }
    }

    /// The last ones made, enough for a whole set: every change in the editor builds the video again.
    /// One takes up to 18 MB, so the system may let go of them when memory runs low.
    private final class Recent: @unchecked Sendable {
        private final class Kept { let layers: PhotoLayers; init(_ layers: PhotoLayers) { self.layers = layers } }
        private let made = NSCache<NSString, Kept>()
        init() { made.countLimit = 8 }
        func of(_ source: Source) -> PhotoLayers? { made.object(forKey: source.name)?.layers }
        func keep(_ layers: PhotoLayers, for source: Source) { made.setObject(Kept(layers), forKey: source.name) }
    }
    private static let recent = Recent()

    /// The layers of a photo's film, as `placed` shows it. Nil for a video, where everything moves by itself.
    static func of(_ film: AVURLAsset, _ track: AVAssetTrack, placed: Placing, hidden: Int, prepared: (CIImage) -> CIImage) async throws -> PhotoLayers? {
        let rate = try await track.load(.nominalFrameRate), sounds = try await film.loadTracks(withMediaType: .audio)
        guard rate < Float(Still.rate) + 0.5, sounds.isEmpty, kernel != nil else { return nil }
        let source = Source(file: film.url, size: placed.size, focus: placed.focus, whole: placed.finish.whole, mirror: placed.finish.mirror, hidden: hidden)
        if let made = recent.of(source) { return made }
        let maker = AVAssetImageGenerator(asset: film)
        maker.appliesPreferredTrackTransform = false
        // Its numbers mean the same colors as in the frames of the video.
        let first = CIImage(cgImage: try await maker.image(at: .zero).image, options: [.colorSpace: space])
        // Colors are changed later, so moving a slider doesn't start all over.
        var plain = placed
        plain.zoom = 1
        plain.finish.resetColor()
        var near: [Float]?
        if let packed = try? await Still.depth(film), let depth = PhotoDepth.picture(packed, size: first.extent.size) {
            let columns = Relief.columns, rows = Relief.rows, cells = CGRect(x: 0, y: 0, width: columns, height: rows)
            let small = plain.place(depth).transformed(by: CGAffineTransform(scaleX: Double(columns) / plain.size.width, y: Double(rows) / plain.size.height))
            var values = [Float](repeating: 0, count: columns * rows)
            CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false]).render(small, toBitmap: &values, rowBytes: columns * 4, bounds: cells, format: .Rf, colorSpace: nil)
            near = values
        }
        try Task.checkCancellation()
        guard let layers = PhotoLayers(plain.place(prepared(first)), size: plain.size, near: near) else { return nil }
        recent.keep(layers, for: source)
        return layers
    }
}
