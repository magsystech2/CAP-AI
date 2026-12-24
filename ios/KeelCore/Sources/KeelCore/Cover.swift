@preconcurrency import AVFoundation
import CoreImage

/// The still picture people see before they press play.
public struct Cover: Codable, Equatable, Sendable {
    /// The source moment of the picture, so it stays the same when the cut changes.
    public var at: Double
    public var title: Overlay

    public init(at: Double = 0) {
        self.at = at
        title = Overlay(kind: .text, size: 0.13, start: 0)
        (title.y, title.face, title.back) = (0.3, .poster, .outline)
    }

    /// The frame with the title on it.
    public func paint(on frame: CGImage) -> CGImage? {
        guard title.text.contains(where: { !$0.isWhitespace }) else { return frame }
        let picture = CIImage(cgImage: frame), size = picture.extent.size
        guard let words = CaptionPainter().image(title, size: size) else { return frame }
        // Never past the edge, wherever it was dragged.
        let box = words.extent
        let x = box.width > size.width ? size.width / 2 - box.midX : max(0, -box.minX) - max(0, box.maxX - size.width)
        let y = box.height > size.height ? size.height / 2 - box.midY : max(0, -box.minY) - max(0, box.maxY - size.height)
        let whole = words.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: picture)
        return Self.context.createCGImage(whole, from: picture.extent, format: .RGBA8, colorSpace: frame.colorSpace ?? CGColorSpaceCreateDeviceRGB())
    }
    private static let context = CIContext()
}

public extension CutVideo {
    /// The cut without captions or titles, to pick covers from.
    static func bare(_ project: Project, folder: URL, shortSide: Double = 1080) async throws -> (video: CutVideo, plan: CutPlan) {
        let plan = project.plan.length > 0 ? project.plan : project.original
        return (try await build(project, plan: plan, folder: folder, painter: CaptionPainter(), finish: project.finish, shortSide: shortSide), plan)
    }

    /// One finished picture of the cut.
    func frame(at time: Double, within: Double = 0) async throws -> CGImage {
        let maker = AVAssetImageGenerator(asset: asset)
        maker.videoComposition = video
        maker.requestedTimeToleranceBefore = CMTime(seconds: within, preferredTimescale: 600)
        maker.requestedTimeToleranceAfter = CMTime(seconds: within, preferredTimescale: 600)
        return try await maker.image(at: CMTime(seconds: min(max(0, time), max(0, duration - 0.05)), preferredTimescale: 48000)).image
    }
}
