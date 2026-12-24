import CoreGraphics
import CoreImage
import Foundation

/// Camera moves that bring one picture to life, from TrendFrame.
public enum PhotoMove: String, Codable, CaseIterable, Sendable {
    case reveal, glowUp, heartbeat, orbit, beatDrop, memory, starfall, spinDrop

    public var length: Double {
        switch self { case .reveal, .glowUp, .memory: 6; case .orbit, .starfall: 7; case .heartbeat, .beatDrop, .spinDrop: 5 }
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
        switch self {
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
            // Grain that moves, the same way every time.
            let step = floor(t * length * 12)
            if let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
                let grain = noise.transformed(by: CGAffineTransform(translationX: -(step * 37).truncatingRemainder(dividingBy: 400), y: -(step * 53).truncatingRemainder(dividingBy: 400))).cropped(to: whole)
                    .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0.09, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.09, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0.09, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0.09)])
                out = grain.composited(over: out)
            }
            edges(0.4)
        case .starfall:
            tone(0.85, -0.05, 1.02)
            cover(0.08, 0.12, 0.4, 0.22)
        case .spinDrop: edges(0.2)
        }
        return out.cropped(to: whole)
    }
}
