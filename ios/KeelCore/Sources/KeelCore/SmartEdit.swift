@preconcurrency import AVFoundation
import Vision

public struct FocusPoint: Codable, Equatable, Sendable {
    public let time: Double
    public let x: Double
    public let y: Double

    /// Sample source time, so trimming and playback speed do not move the crop.
    public static func track(url: URL, duration: Double) async throws -> [FocusPoint] {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 480, height: 480)
        maker.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        maker.requestedTimeToleranceAfter = maker.requestedTimeToleranceBefore
        var points: [FocusPoint] = []
        for t in stride(from: 0.0, to: duration, by: max(0.5, duration / 360)) {
            try Task.checkCancellation()
            guard let frame = try? await maker.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { continue }
            let request = VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(cgImage: frame.image, options: [:]).perform([request])
            guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { continue }
            let box = face.boundingBox
            let x = Double(box.midX), y = 1 - Double(box.midY)
            let last = points.last
            let gain = last.map { t - $0.time < 1.5 ? 0.55 : 1.0 } ?? 1.0
            points.append(FocusPoint(time: t, x: x * gain + (last?.x ?? x) * (1 - gain),
                                     y: y * gain + (last?.y ?? y) * (1 - gain)))
        }
        return points
    }

    static func position(_ path: [FocusPoint], at t: Double) -> CGPoint? {
        guard let first = path.first else { return nil }
        var low = 0, high = path.count
        while low < high {
            let mid = (low + high) / 2
            if path[mid].time < t { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return CGPoint(x: first.x, y: first.y) }
        let a = path[low - 1]
        guard low < path.count else { return CGPoint(x: a.x, y: a.y) }
        let b = path[low], f = (t - a.time) / max(0.001, b.time - a.time)
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}

public enum CutEffect: String, CaseIterable, Codable, Sendable {
    case none = "Cut", black = "Fade through black", white = "Fade through white", zoom = "Zoom"
    func amount(elapsed: Double, length: Double, incoming: Bool, outgoing: Bool, duration: Double) -> Double {
        guard self != .none, length > 0 else { return 0 }
        let ramp = min(length * 0.45, max(0.05, duration / 2))
        let distance = min(incoming ? elapsed : length, outgoing ? length - elapsed : length)
        let f = max(0, min(1, 1 - distance / ramp))
        return f * f * (3 - 2 * f)
    }
}

public struct PulseEstimate: Sendable {
    public let bpm: Int
    public let offset: Double

    public static func analyze(_ url: URL) async throws -> PulseEstimate? {
        let asset = AVURLAsset(url: url)
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 4 else { return nil }
        let audio = try await Media.pcm(asset, duration: min(40, length))
        var envelope: [Double] = []
        for start in stride(from: 0, through: audio.count - 160, by: 160) {
            let energy = audio[start..<(start + 160)].reduce(Float(0)) { $0 + $1 * $1 }
            envelope.append(sqrt(Double(energy)))
        }
        return detect(envelope)
    }

    /// Correlate energy onsets at 100 Hz. Reject weak or non-periodic input.
    static func detect(_ envelope: [Double]) -> PulseEstimate? {
        guard envelope.count >= 400 else { return nil }
        let peaks = zip(envelope, envelope.dropFirst()).map { max(0, $0.1 - $0.0) }
        let power = peaks.reduce(0.0) { $0 + $1 * $1 }
        guard power > 0.001 else { return nil }
        var best = 0.15, lag = 0
        for step in 30...100 {
            var value = 0.0
            for i in step..<peaks.count { value += peaks[i] * peaks[i-step] }
            let score = value / power
            if score > best { best = score; lag = step }
        }
        guard lag > 0 else { return nil }
        var bins = [Double](repeating: 0, count: lag)
        for (i, peak) in peaks.enumerated() { bins[(i + 1) % lag] += peak }
        let start = bins.indices.max { bins[$0] < bins[$1] } ?? 0
        return PulseEstimate(bpm: Int((6000.0 / Double(lag)).rounded()), offset: Double(start) / 100)
    }
}

extension StudioAction {
    public static func refine(_ current: [StudioAction], with changes: [StudioAction]) -> [StudioAction] {
        var result = current
        for change in changes {
            if change.group == 0 { result = [] }
            result.removeAll { $0.group == change.group }
            result.append(change)
        }
        return result
    }
}
