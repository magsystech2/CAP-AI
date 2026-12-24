import CoreGraphics
import CoreImage
import Foundation

/// Camera moves that bring one picture to life, from TrendFrame.
public enum PhotoMove: String, Codable, CaseIterable, Sendable {
    case reveal, glowUp, heartbeat, orbit, beatDrop, memory, starfall, spinDrop
    case spotlight, drift, slowBurn, goldenHour, moonrise, pulse, breathe, ripple, flashback, beatCut, handheld, dreamFloat, vertigo

    public var length: Double {
        switch self { 
        case .reveal, .glowUp, .memory, .drift, .slowBurn, .goldenHour, .breathe, .ripple, .dreamFloat: 6
        case .orbit, .starfall, .moonrise: 7
        case .heartbeat, .beatDrop, .spinDrop, .spotlight, .pulse, .flashback, .beatCut, .handheld, .vertigo: 5
        }
    }

    /// Where the camera is. Shares of the picture, y down, degrees clockwise.
    struct Camera: Equatable { var scale = 1.0, x = 0.0, y = 0.0, turn = 0.0, pulse = 0.0, drop = 0.0 }

    /// At a share of the clip, always close enough that no edge shows.
    func camera(_ share: Double, aspect: Double) -> Camera {
        let t = min(1, max(0, share)), ease = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        var out = Camera()
        switch self {
        case .reveal: out.scale = 1.3 - 0.3 * ease
        case .glowUp: out.scale = 1 + 0.08 * ease
        case .memory: out.scale = 1 + 0.15 * ease
        case .heartbeat:
            // Two thumps on every beat.
            let phase = Self.rest(t * 8)
            out.pulse = max(Self.thump(phase), 0.6 * Self.thump(phase - 0.22))
            out.scale = 1 + 0.08 * out.pulse
        case .orbit:
            let angle = 2 * Double.pi * t
            out = Camera(scale: 1.22 + 0.04 * sin(angle), x: 0.035 * cos(angle), y: 0.035 * sin(angle), turn: 3.5 * sin(angle))
        case .starfall: out = Camera(scale: 1.18, y: -0.12 * (ease - 0.5))
        case .spotlight: out.scale = 1.04 + 0.08 * ease
        case .drift: out = Camera(scale: 1.2, x: -0.16 * (ease - 0.5))
        case .slowBurn: out.scale = 1 + 0.25 * ease
        case .goldenHour: out.scale = 1 + 0.2 * ease
        case .moonrise: out = Camera(scale: 1.18, y: 0.12 * (ease - 0.5))
        case .pulse:
            out.pulse = exp(-Self.rest(t * 10) * 9)
            out.scale = 1 + 0.1 * out.pulse
        case .breathe: out.scale = 1 + 0.06 * pow(sin(.pi * t), 2)
        case .ripple:
            // A soft swell each time a ripple leaves the middle.
            let phase = Self.rest(t * 3)
            out.scale = 1.08 + 0.05 * (phase < 0.5 ? pow(sin(2 * .pi * phase), 2) : 0)
        case .flashback:
            out.pulse = exp(-Self.rest(t * 3) * 9)
            out.scale = 1.05 + 0.2 * ease + 0.05 * out.pulse
        case .beatCut:
            // Snaps closer on each of five beats.
            out.scale = 1 + 0.07 * min(4, floor(t * 5)) + 0.03 * exp(-Self.rest(t * 5) * 9)
        case .handheld:
            // Layered waves look like a hand, and are the same every time.
            out = Camera(scale: 1.14 + 0.04 * ease, x: 0.01 * (sin(t * 23) + 0.5 * sin(t * 61 + 1.3)), y: 0.01 * (sin(t * 19 + 0.7) + 0.5 * sin(t * 53)), turn: 0.9 * sin(t * 29))
        case .dreamFloat:
            let angle = 2 * Double.pi * t
            out = Camera(scale: 1.16 + 0.03 * sin(angle), x: 0.018 * cos(angle), y: 0.024 * sin(angle), turn: 1.2 * sin(angle))
        case .vertigo: out = Camera(scale: 1 + 0.55 * ease * ease, turn: 2.5 * ease * ease)
        case .spinDrop:
            let landed = 1 - pow(1 - min(1, t / 0.55), 3)
            out = Camera(scale: 1.83 - 0.75 * landed, turn: -24 * (1 - landed))
        case .beatDrop:
            // Ten beats: they grow, double up, and the fifth one lands.
            let hit = 0.5
            if t < hit {
                let build = t / hit, kick = exp(-Self.rest(t * (t >= 0.3 ? 20 : 10)) * 9), amount = 0.12 + 0.3 * build * build
                out = Camera(scale: 1.04 + 0.18 * (0.25 * build + 0.6 * amount * kick), pulse: kick * amount / 0.42)
            } else {
                let since = (t - hit) * length, drop = exp(-since * 2.2), kick = exp(-Self.rest(t * 10) * 9)
                out = Camera(scale: 1.04 + 0.18 * (0.35 + 0.65 * drop + 0.18 * kick * (1 - drop)), turn: 1.4 * drop * sin(since * 20), pulse: max(kick * 0.6, drop), drop: drop)
            }
        }
        out.scale = max(out.scale, Self.cover(out, aspect: aspect))
        return out
    }

    /// The smallest scale at which a picture that just fills the frame still covers its corners.
    static func cover(_ camera: Camera, aspect: Double) -> Double {
        let wide = aspect / 2, tall = 0.5, turn = camera.turn * .pi / 180
        var need = 1.0
        for x in [-wide, wide] { for y in [-tall, tall] {
            let dx = x - camera.x * aspect, dy = y - camera.y
            need = max(need, abs(dx * cos(turn) + dy * sin(turn)) / wide, abs(dy * cos(turn) - dx * sin(turn)) / tall)
        } }
        return need
    }

    private static func rest(_ x: Double) -> Double { x - floor(x) }
    private static func thump(_ x: Double) -> Double { x <= 0 ? 0 : min(1, (1 - exp(-x * 60)) * exp(-x * 12) / 0.585) }

    /// The picture, already filling the frame, as this move shows it.
    func draw(_ picture: CIImage, share: Double, size: CGSize) -> CIImage {
        let t = min(1, max(0, share)), camera = camera(t, aspect: size.width / size.height), whole = CGRect(origin: .zero, size: size)
        var out = picture.transformed(by: CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
            .concatenating(CGAffineTransform(scaleX: camera.scale, y: camera.scale))
            .concatenating(CGAffineTransform(rotationAngle: -camera.turn * .pi / 180))
            .concatenating(CGAffineTransform(translationX: size.width * (0.5 + camera.x), y: size.height * (0.5 - camera.y)))).cropped(to: whole)
        func smooth(_ from: Double, _ to: Double) -> Double { let x = min(1, max(0, (t - from) / (to - from))); return x * x * (3 - 2 * x) }
        func tone(_ color: Double, _ light: Double, _ contrast: Double) {
            out = out.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: color, kCIInputBrightnessKey: light, kCIInputContrastKey: contrast]).cropped(to: whole)
        }
        func round(_ x: Double, _ y: Double, _ from: Double, _ to: Double, _ inner: CIColor, _ outer: CIColor) -> CIImage {
            CIFilter(name: "CIRadialGradient", parameters: [kCIInputCenterKey: CIVector(x: x * size.width, y: y * size.height), "inputRadius0": from * size.height, "inputRadius1": to * size.height, "inputColor0": inner, "inputColor1": outer])?.outputImage?.cropped(to: whole) ?? CIImage.empty()
        }
        func edges(_ dark: Double) {
            out = round(0.5, 0.5, 0.26, 0.62, CIColor(red: 0, green: 0, blue: 0, alpha: 0), CIColor(red: 0, green: 0, blue: 0, alpha: dark)).composited(over: out)
        }
        func cover(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) {
            guard alpha > 0.004 else { return }
            out = CIImage(color: CIColor(red: red, green: green, blue: blue, alpha: alpha)).cropped(to: whole).composited(over: out)
        }
        /// Grain that moves, the same way every time.
        func grain(_ alpha: Double) {
            let step = floor(t * length * 12), tint = CIVector(x: 0, y: alpha, z: 0, w: 0)
            guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return }
            out = noise.transformed(by: CGAffineTransform(translationX: -(step * 37).truncatingRemainder(dividingBy: 400), y: -(step * 53).truncatingRemainder(dividingBy: 400))).cropped(to: whole)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": tint, "inputGVector": tint, "inputBVector": tint, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
                .composited(over: out)
        }
        /// Light around a point. Shares of the picture from the bottom left; the radius is of its height.
        func light(_ x: Double, _ y: Double, _ radius: Double, _ red: Double, _ green: Double, _ blue: Double, _ alpha: Double, core: Double = 0) {
            let inner = CIColor(red: red, green: green, blue: blue, alpha: alpha), outer = CIColor(red: red, green: green, blue: blue, alpha: 0)
            // Without a core it fades like real light, with no edge to see.
            let glow = core > 0 ? round(x, y, radius * core, radius, inner, outer)
                : CIFilter(name: "CIGaussianGradient", parameters: [kCIInputCenterKey: CIVector(x: x * size.width, y: y * size.height), "inputColor0": inner, "inputColor1": outer, kCIInputRadiusKey: radius * size.height])?.outputImage?.cropped(to: whole) ?? CIImage.empty()
            out = glow.composited(over: out)
        }
        /// Colored light over everything. Black stays black.
        func filtered(_ red: Double, _ green: Double, _ blue: Double) {
            out = out.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: red, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: green, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: blue, w: 0)]).cropped(to: whole)
        }
        let ease = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        switch self {
        case .spotlight:
            // Out of focus at first; the light finds the subject as it sharpens.
            let soft = 1 - smooth(0.04, 0.6)
            if soft > 0.01 { out = out.clampedToExtent().applyingGaussianBlur(sigma: size.width * 0.02 * soft).cropped(to: whole) }
            light(0.5, 0.52, 0.62 - 0.14 * ease, 1, 0.95, 0.87, 0.13 * smooth(0, 0.7))
            edges(0.3 + 0.4 * smooth(0, 0.8))
        case .drift, .pulse: edges(0.2)
        case .slowBurn:
            let flicker = 0.92 + 0.08 * sin(6 * .pi * t), x = 0.84 - 0.24 * ease, y = 0.8 - 0.04 * ease
            light(x, y, 0.45, 1, 0.7, 0.42, 0.42 * flicker)
            light(x, y, 0.06, 1, 0.96, 0.88, 0.75 * flicker, core: 0.2)
            // One thin streak through the light.
            let streak = CIImage(color: CIColor(red: 1, green: 0.82, blue: 0.6, alpha: 0.34 * flicker)).cropped(to: CGRect(x: 0, y: size.height * (y - 0.002), width: size.width, height: size.height * 0.004)).applyingGaussianBlur(sigma: size.height * 0.002)
            out = streak.composited(over: out).cropped(to: whole)
            grain(0.05)
        case .goldenHour:
            filtered(1.12, 0.95, 0.68)
            tone(1.1, 0, 1.03)
            light(0.8, 0.86 - 0.03 * ease, 0.7, 1, 0.75, 0.42, 0.42 * (0.7 + 0.3 * ease))
        case .moonrise:
            // The light goes, and what is left turns blue.
            let night = smooth(0, 0.55)
            filtered(1 - 0.8 * night, 1 - 0.7 * night, 1 - 0.38 * night)
            let up = smooth(0, 0.3), x = 0.7, y = 0.58 + 0.25 * ease
            light(x, y, 0.27, 0.6, 0.72, 1, 0.26 * up)
            light(x, y, 0.045, 0.97, 0.975, 1, 0.95 * up, core: 0.9)
            // Faint gray seas, so it looks like the moon and not a lamp.
            for (dx, dy, wide) in [(-0.3, 0.18, 0.4), (0.24, -0.1, 0.32), (-0.04, -0.36, 0.26)] {
                light(x + dx * 0.045 * size.height / size.width, y + dy * 0.045, 0.045 * wide, 0.6, 0.65, 0.76, 0.5 * up, core: 0.3)
            }
        case .breathe: cover(0, 0, 0, 0.45 * (1 - smooth(0, 0.14) + smooth(0.86, 1)))
        case .ripple:
            let far = hypot(size.width, size.height) * 0.62, middle = CIVector(x: size.width / 2, y: size.height * 0.54)
            for old in 0..<2 {
                let born = floor(t * 3) - Double(old), age = (t * 3 - born) / 2
                guard born >= 0, age < 1 else { continue }
                let radius = far * (1 - pow(1 - age, 3)), wide = size.width * (0.03 + 0.05 * age), alpha = 0.34 * pow(1 - age, 1.6)
                guard radius > wide else { continue }
                out = out.clampedToExtent().applyingFilter("CITorusLensDistortion", parameters: [kCIInputCenterKey: middle, kCIInputRadiusKey: radius, kCIInputWidthKey: wide, "inputRefraction": 1 + 0.5 * (1 - age)]).cropped(to: whole)
                func disc(_ from: Double, _ to: Double, _ alpha: Double) -> CIImage {
                    round(0.5, 0.54, from / size.height, to / size.height, CIColor(red: 0.8, green: 0.94, blue: 1, alpha: alpha), CIColor(red: 0.8, green: 0.94, blue: 1, alpha: 0))
                }
                // A disc with its middle taken out is a ring.
                out = disc(radius, radius + wide, alpha).applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: disc(radius - wide, radius, 1)]).composited(over: out).cropped(to: whole)
            }
        case .flashback:
            tone(0.75, 0, 1.08)
            grain(0.09)
            edges(0.3)
            cover(1, 1, 1, 0.6 * camera.pulse)
        case .beatCut: edges(0.35)
        case .handheld:
            tone(0.88, 0.01, 1.05)
            grain(0.08)
            edges(0.4)
        case .dreamFloat:
            light(0.26, 0.88, 0.65, 1, 0.84, 0.68, 0.42 * (0.85 + 0.15 * sin(2 * .pi * t)))
        case .vertigo: edges(0.25 + 0.3 * ease)
        case .reveal: cover(0, 0, 0, 0.55 * (1 - smooth(0, 0.6)))
        case .glowUp:
            let up = smooth(0.15, 0.65)
            tone(0.45 + 0.75 * up, -0.05 + 0.07 * up, 0.92 + 0.14 * up)
            // One soft band of light crosses as the color arrives.
            let across = (t - 0.4) / 0.3
            if across > 0, across < 1 {
                let wide = size.width * 0.14
                let band = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.4 * sin(.pi * across))).cropped(to: CGRect(x: -wide / 2, y: -size.height, width: wide, height: size.height * 2)).applyingGaussianBlur(sigma: wide * 0.35)
                    .transformed(by: CGAffineTransform(rotationAngle: -0.35).concatenating(CGAffineTransform(translationX: size.width * (1.8 * across - 0.4), y: size.height / 2)))
                out = band.composited(over: out).cropped(to: whole)
            }
        case .heartbeat: edges(0.35 + 0.25 * camera.pulse)
        case .orbit: edges(0.25)
        case .beatDrop:
            edges(0.45)
            cover(1, 1, 1, t >= 0.5 ? 0.85 * pow(camera.drop, 3) : 0)
        case .memory:
            out = out.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.6]).cropped(to: whole)
            tone(1.1, 0.01, 0.94)
            let leak = 0.3 + 0.2 * sin(2 * .pi * t)
            out = round(1.02 - 0.12 * t, 0.8, 0, 0.5, CIColor(red: 1, green: 0.5, blue: 0.16, alpha: leak), CIColor(red: 1, green: 0.5, blue: 0.16, alpha: 0)).composited(over: out)
            grain(0.09)
            edges(0.4)
        case .starfall:
            tone(0.9, -0.01, 1)
            cover(0.08, 0.12, 0.4, 0.22)
        case .spinDrop: edges(0.2)
        }
        return out.cropped(to: whole)
    }
}
