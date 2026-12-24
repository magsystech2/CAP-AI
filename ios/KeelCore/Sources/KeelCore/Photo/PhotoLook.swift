import CoreGraphics
import CoreImage
import Foundation

/// What TrendFrame can do to a photo before it becomes a clip. Everything runs on the phone.
public enum PhotoFix: String, CaseIterable, Sendable {
    case restore, colorize, blackAndWhite, oldPhoto

    public var title: String {
        switch self { case .restore: "Restore"; case .colorize: "Colorize"; case .blackAndWhite: "Black and white"; case .oldPhoto: "Old photo" }
    }

    /// Whether this photo is black and white, so color can be added.
    public static func canColorize(_ picture: CGImage) async -> Bool {
        guard PhotoFixer.shared.colorizerIsAvailable else { return false }
        return await PhotoFixer.shared.analyze(picture).offersColorize
    }

    /// Always from the untouched photo, and in the same order: repaired, colored, then the look.
    public static func apply(_ fixes: Set<PhotoFix>, to picture: CGImage) async throws -> CGImage {
        try await apply(fixes, to: picture, with: PhotoFixer.shared)
    }

    static func apply(_ fixes: Set<PhotoFix>, to picture: CGImage, with fixer: PhotoFixer) async throws -> CGImage {
        var out = picture
        if fixes.contains(.restore) {
            let analysis = await fixer.analyze(out)
            if case .restored(let better) = try await fixer.restore(out, analysis: analysis) { out = better }
        }
        if fixes.contains(.colorize) { out = try await fixer.colorize(out) { _ in } }
        try Task.checkCancellation()
        let look: LookID? = fixes.contains(.oldPhoto) ? .oldPhoto : fixes.contains(.blackAndWhite) ? .blackAndWhite : nil
        guard let look else { return out }
        let done = out
        return try await Task.detached(priority: .userInitiated) {
            let size = CGSize(width: done.width, height: done.height)
            let print = look == .oldPhoto ? PrintContext.make(photo: done) : .none
            let image = LookRenderer.apply(look, to: CIImage(cgImage: done), frame: 0, frameCount: 1, renderSize: size, tuning: LookTuning(), print: print)
            guard let made = FinishContext.shared.createCGImage(image, from: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: FinishContext.sRGB) else { throw PhotoFixError.outOfMemory }
            return made
        }.value
    }

    /// Frees the color model, which is large.
    public static func finish() async { await PhotoFixer.shared.releaseColorizer() }
}

enum LookID { case blackAndWhite, oldPhoto }

/// Deterministic pseudo-random numbers in 0..<1, so every render of a frame is identical.
enum Noise {
    static func unit(_ a: Int, _ b: Int) -> Double {
        var x = (UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15) ^ (UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F)
        x ^= x >> 31
        x &*= 0xBF58_476D_1CE4_E5B9
        x ^= x >> 27
        x &*= 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x >> 11) / Double(UInt64(1) << 53)
    }
}
