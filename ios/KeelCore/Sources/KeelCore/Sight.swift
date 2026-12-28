@preconcurrency import AVFoundation
import Vision

/// Looks at a few small frames, on this device, to find the faces and silent moments worth keeping.
public enum Sight {
    struct Seen: Equatable { var face: Bool; var hand: Bool }

    public static func look(_ asset: AVURLAsset, clip: inout Clip, take: inout Take) async {
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 480, height: 480)
        maker.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        maker.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        var faces: [Clip.Face] = []
        func see(_ time: Double, hands: Bool = true) async -> Seen? {
            guard let image = try? await maker.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { return nil }
            let face = VNDetectFaceRectanglesRequest(), hand = VNDetectHumanHandPoseRequest()
            guard (try? VNImageRequestHandler(cgImage: image).perform(hands ? [face, hand] : [face])) != nil else { return nil }
            let largest = face.results?.max { $0.boundingBox.width < $1.boundingBox.width }
            if let box = largest?.boundingBox { faces.append(Clip.Face(at: time, x: box.midX, y: 1 - box.midY)) }
            return Seen(face: largest != nil, hand: hand.results?.contains { $0.confidence > 0.6 } ?? false)
        }
        let talking = take.words.filter { $0.kind != .pause && $0.auto == nil }
        var usual: [Seen] = []
        for step in 0..<min(6, talking.count) {
            let word = talking[step * talking.count / min(6, talking.count)]
            if let seen = await see((word.start + word.end) / 2) { usual.append(seen) }
        }
        for index in take.words.indices.dropFirst().dropLast() where take.words[index].kind == .pause {
            let pause = take.words[index]
            guard pause.length >= 1.2, pause.length <= 12, !Task.isCancelled else { continue }
            var seen: [Seen] = []
            for share in [0.25, 0.5, 0.75] { if let look = await see(pause.start + pause.length * share) { seen.append(look) } }
            if isShot(seen, usual: usual) { take.words[index].auto = .shot }
        }
        // More looks along the way, for someone who moves or a video of several shots.
        for time in along(talking) where !Task.isCancelled { _ = await see(time, hands: false) }
        if !faces.isEmpty {
            let x = faces.map(\.x).sorted(), y = faces.map(\.y).sorted()
            clip.focusX = x[x.count / 2]
            clip.focusY = y[y.count / 2]
            clip.faces = faces.sorted { $0.at < $1.at }
        }
    }

    /// About one moment every two seconds of talking, and no more than 48 in all.
    static func along(_ talking: [Word]) -> [Double] {
        let long = talking.reduce(0) { $0 + $1.length }, step = max(2, long / 48)
        var next = step / 2, passed = 0.0, moments: [Double] = []
        for word in talking {
            while passed + word.length > next { moments.append(word.start + next - passed); next += step }
            passed += word.length
        }
        return moments
    }

    /// A silent moment is a shot when a hand comes into view, or the face leaves it, unlike when the person talks.
    static func isShot(_ seen: [Seen], usual: [Seen]) -> Bool {
        guard seen.count >= 2, usual.count >= 3 else { return false }
        func most(_ list: [Seen], _ test: (Seen) -> Bool) -> Bool { list.filter(test).count * 2 > list.count }
        return (most(seen, \.hand) && !most(usual, \.hand)) || (most(seen) { !$0.face } && most(usual, \.face))
    }
}
