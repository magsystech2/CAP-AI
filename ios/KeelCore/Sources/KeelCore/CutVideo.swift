@preconcurrency import AVFoundation
import CoreImage
import Vision

/// The cut as something that plays or exports. Built from one plan on the untouched originals.
public struct CutVideo: @unchecked Sendable {
    public let asset: AVComposition
    public let mix: AVAudioMix
    public let video: AVVideoComposition
    public let duration: Double
    public let size: CGSize

    public static func build(_ project: Project, plan: CutPlan, folder: URL, painter: CaptionPainter, finish: Finish, sounds: [Sound] = [], shortSide: Double, includeCutaway: Bool = true, styled: Bool = true, strict: Bool = true) async throws -> CutVideo {
        guard let main = project.clips.first else { throw MediaError.unreadable }
        // The preview carries on without a lost file. A finished video must never leave something out without saying so.
        if strict, let lost = project.overlays.first(where: { item in item.file.map { !FileManager.default.fileExists(atPath: folder.appending(path: $0).path) } ?? false }) {
            throw MediaError.exportFailed("A picture on this video is missing\(lost.text.isEmpty ? "" : " (\(lost.text))"). Remove it or add it again, then export.")
        }
        let composition = AVMutableComposition()
        let clock: CMTimeScale = 48000
        func time(_ seconds: Double) -> CMTime { CMTime(value: CMTimeValue((seconds * Double(clock)).rounded()), timescale: clock) }

        // A track does not keep its asset alive, and inserting from a lost asset fails.
        struct Source { var asset: AVURLAsset; var picture: AVAssetTrack; var sound: AVAssetTrack?; var heard: CMTimeRange; var seen: CMTimeRange; var turn: CGAffineTransform
                        var videoOut: AVMutableCompositionTrack; var audioOut: AVMutableCompositionTrack; var volume: AVMutableAudioMixInputParameters }
        var sources: [Int: Source] = [:]
        for index in Set(plan.pieces.map(\.clip)) {
            let asset = AVURLAsset(url: folder.appending(path: project.clips[index].file), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let picture = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
            let sound = try await asset.loadTracks(withMediaType: .audio).first
            guard let videoOut = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let audioOut = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MediaError.unreadable }
            sources[index] = Source(asset: asset, picture: picture, sound: sound, heard: try await sound?.load(.timeRange) ?? .zero, seen: try await shown(picture), turn: try await picture.load(.preferredTransform),
                                    videoOut: videoOut, audioOut: audioOut, volume: AVMutableAudioMixInputParameters(track: audioOut))
        }

        // The frame everything is drawn into.
        let ratio = finish.shape.ratio ?? main.info.width / main.info.height
        let template = styled ? project.template : nil
        // A template draws its own words and shapes, so a small first photo must not make them small.
        let short = template != nil ? shortSide : min(shortSide, min(main.info.width, main.info.height))
        func even(_ value: Double) -> Double { (value / 2).rounded() * 2 }
        let size = ratio < 1 ? CGSize(width: even(short), height: even(short / ratio)) : CGSize(width: even(short * ratio), height: even(short))

        // Voiceovers turn the take down while they play.
        let voices = sounds.filter { $0.kind == .voice }
        var spoken: [Span] = []
        for voice in voices {
            let length = (try? await AVURLAsset(url: folder.appending(path: voice.file)).load(.duration).seconds) ?? 0
            let start = plan.output(at: voice.start)
            spoken.append(Span(start, start + length))
        }

        let stage = template.map { Stage($0, size: size) }
        struct Layer {
            let id: CMPersistentTrackID
            let range: CMTimeRange
            let placement: Placing
            let origin: CGPoint
        }
        var layers: [Layer] = []
        let background = project.cutaway.map { [InsetVideo(file: $0.file, start: $0.start, length: $0.length, scale: 1)] } ?? []
        for layer in background + project.videoLayers where includeCutaway && layer.start < plan.length {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: folder.appending(path: layer.file), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
            let range = try await shown(track)
            let sourceIn = time(max(0, layer.sourceIn))
            let duration = min(range.duration - sourceIn, time(min(layer.length, plan.length - layer.start)))
            guard duration > .zero else { continue }
            guard let output = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MediaError.noVideo }
            let interval = CMTimeRange(start: time(layer.start), duration: duration)
            try output.insertTimeRange(CMTimeRange(start: range.start + sourceIn, duration: duration), of: track, at: interval.start)
            let turn = try await track.load(.preferredTransform)
            let natural = try await track.load(.naturalSize)
            let rotated = CGRect(origin: .zero, size: natural).applying(turn).standardized.size
            var box = size
            if layer.scale < 1, rotated.width > 0, rotated.height > 0 {
                let factor = min(size.width / rotated.width, size.height / rotated.height) * layer.scale
                box = CGSize(width: rotated.width * factor, height: rotated.height * factor)
            }
            let origin = CGPoint(x: (size.width - box.width) * layer.x, y: (size.height - box.height) * (1 - layer.y))
            let placement = Placing(turn: turn, size: box, zoom: 1, focus: CGPoint(x: 0.5, y: 0.5), finish: Finish())
            layers.append(Layer(id: output.trackID, range: interval, placement: placement, origin: origin))
            withExtendedLifetime(asset) {}
        }
        let windows = finish.duckMusic == true || finish.quietPauses == true ? project.speechWindows(plan, voices: spoken) : []
        let aims = project.aims(plan.pieces)
        var cursor = CMTime.zero, played = 0.0
        var instructions: [FrameInstruction] = []
        var zoomed = false, lastLength = 0.0
        var before: (shot: Stage.Shot, clip: Int, seen: CMTimeRange)?
        let fade = time(0.01)
        for (index, piece) in plan.pieces.enumerated() {
            guard let source = sources[piece.clip] else { continue }
            let clip = project.clips[piece.clip]
            let range = CMTimeRange(start: time(piece.span.start - clip.start), end: time(piece.span.end - clip.start))
            played += piece.span.length
            let end = time(played / plan.speed)
            // Picture and sound always take the same range at the same moment, so they cannot drift apart.
            // A picture that starts after the sound, as trimmed videos often do, holds its first frame until then.
            let visible = range.intersection(source.seen)
            var filled = CMTime.zero
            if !visible.isEmpty {
                filled = visible.start - range.start
                if filled > .zero {
                    let one = min(visible.duration, time(1 / max(1, clip.info.fps)))
                    try source.videoOut.insertTimeRange(CMTimeRange(start: visible.start, duration: one), of: source.picture, at: cursor)
                    source.videoOut.scaleTimeRange(CMTimeRange(start: cursor, duration: one), toDuration: filled)
                }
                try source.videoOut.insertTimeRange(visible, of: source.picture, at: cursor + filled)
                filled = filled + visible.duration
            }
            let audible = range.intersection(source.heard)
            let target = end - cursor
            if let original = source.sound, !audible.isEmpty, !(styled && project.mutesClips == true) {
                // Sound that starts late keeps its place, so a speed change moves it exactly as far as the picture.
                let at = cursor + time((audible.start - range.start).seconds / plan.speed)
                try source.audioOut.insertTimeRange(audible, of: original, at: at)
                if target != range.duration {
                    source.audioOut.scaleTimeRange(CMTimeRange(start: at, duration: audible.duration), toDuration: min(time(audible.duration.seconds / plan.speed), end - at))
                }
            }
            if target != range.duration, filled > .zero {
                source.videoOut.scaleTimeRange(CMTimeRange(start: cursor, duration: filled), toDuration: filled == range.duration ? target : min(time(filled.seconds / plan.speed), target))
            }

            // Two short dips at a join hide clicks without changing any length.
            let level = Float(spoken.contains { $0.start < end.seconds - 0.05 && $0.end > cursor.seconds + 0.05 } ? 0.2 : 1)
            if index > 0 { source.volume.setVolumeRamp(fromStartVolume: 0, toEndVolume: level, timeRange: CMTimeRange(start: cursor, duration: fade)) }
            else { source.volume.setVolume(level, at: .zero) }
            if index + 1 < plan.pieces.count { source.volume.setVolumeRamp(fromStartVolume: level, toEndVolume: 0, timeRange: CMTimeRange(start: end - fade, duration: fade)) }

            // Attenuate room tone only inside clearly identified gaps, leaving join fades alone.
            if finish.quietPauses == true, project.hasTranscript, source.sound != nil {
                for (a, b) in zip(windows, windows.dropFirst()) where a.end >= cursor.seconds + 0.02 && b.start <= end.seconds - 0.02 && b.start - a.end > 0.12 {
                    let ramp = time(0.04)
                    source.volume.setVolumeRamp(fromStartVolume: level, toEndVolume: level * 0.2,
                                                timeRange: CMTimeRange(start: time(a.end), duration: ramp))
                    source.volume.setVolumeRamp(fromStartVolume: level * 0.2, toEndVolume: level,
                                                timeRange: CMTimeRange(start: time(b.start) - ramp, duration: ramp))
                }
            }

            // The picture steps in and out at cuts, but never on a flash of a shot.
            let wasNear = zoomed
            if index > 0, lastLength >= 1 { zoomed.toggle() }
            lastLength = piece.span.length
            let near = zoomed, began = cursor.seconds, shot = end.seconds - cursor.seconds
            let placed = Placing(turn: source.turn, size: size, zoom: 1, focus: aims[index], finish: finish)
            let interval = CMTimeRange(start: cursor, end: end)
            let visibleLayers = layers.filter { !interval.intersection($0.range).isEmpty }
            // While one shot gives way to the next, the first holds its last frame on its own track.
            var dressing = clip.dressing ?? Dressing(.full, .cut)
            if before?.clip == piece.clip { dressing.entrance = .cut }
            var held: (track: CMPersistentTrackID, shot: Stage.Shot)?
            if stage != nil, Stage.showsBefore(dressing.entrance), let last = before, let old = sources[last.clip], !last.seen.isEmpty {
                let one = min(last.seen.duration, time(1 / max(1, project.clips[last.clip].info.fps)))
                try old.videoOut.insertTimeRange(CMTimeRange(start: last.seen.end - one, duration: one), of: old.picture, at: cursor)
                old.videoOut.scaleTimeRange(CMTimeRange(start: cursor, duration: one), toDuration: time(Stage.entry(dressing, length: shot) + 0.05))
                held = (old.videoOut.trackID, last.shot)
            }
            let behind = finish.portraitBlur == true || finish.replaceBackground == true
            // A photo that moves in 3D is pulled apart before the first frame is needed.
            var parts: PhotoLayers?
            if stage != nil, dressing.move == .photo3D {
                parts = try await PhotoLayers.of(source.asset, source.picture, placed: placed, hidden: behind ? finish.replaceBackground == true ? 2 : 1 : 0) {
                    behind ? portraitBackground($0, replace: finish.replaceBackground == true) : $0
                }
            }
            let scene = Stage.Shot(dressing: dressing, placed: placed, index: index, length: shot, layers: parts)
            before = (scene, piece.clip, visible)
            instructions.append(FrameInstruction(track: source.videoOut.trackID, layers: visibleLayers.map { $0.id } + (held.map { [$0.track] } ?? []), range: interval) { [held] frame, extras, now in
                let zoom = finish.scale(near: near, wasNear: wasNear, at: now - began, length: shot)
                var image: CIImage
                if let stage {
                    var scene = scene
                    scene.placed.zoom = zoom
                    let old = held.flatMap { held in extras[held.track].map { (held.shot, $0) } }
                    image = stage.draw(scene, behind ? portraitBackground(frame, replace: finish.replaceBackground == true) : frame, at: now - began, now: now, before: old)
                } else {
                    var placed = placed
                    placed.zoom = zoom
                    let base = placed.place(frame).cropped(to: CGRect(origin: .zero, size: size))
                    image = behind ? portraitBackground(base, replace: finish.replaceBackground == true) : base
                }
                for layer in visibleLayers where now >= layer.range.start.seconds - 0.001 && now < layer.range.end.seconds - 0.001 {
                    guard let extra = extras[layer.id] else { continue }
                    let inset = layer.placement.place(extra)
                        .cropped(to: CGRect(origin: .zero, size: layer.placement.size))
                        .transformed(by: CGAffineTransform(translationX: layer.origin.x, y: layer.origin.y))
                    image = inset.composited(over: image)
                }
                image = FilmFinish.draw(image, grain: finish.grain == true, light: finish.light == true, at: now, size: size)
                return painter.paint(image, at: now, size: size).cropped(to: CGRect(origin: .zero, size: size))
            })
            cursor = end
        }
        withExtendedLifetime(sources) {}
        guard cursor > .zero else { throw MediaError.exportFailed("Everything is cut. Bring back a word first.") }

        // A track with nothing on it, as silent clips leave, stops the whole export.
        var volumes: [AVMutableAudioMixInputParameters] = []
        for source in sources.values {
            if source.audioOut.segments.allSatisfy(\.isEmpty) { composition.removeTrack(source.audioOut) }
            else { volumes.append(source.volume) }
        }
        for sound in sounds {
            let asset = AVURLAsset(url: folder.appending(path: sound.file))
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let range = try? await track.load(.timeRange), range.duration > .zero,
                  let out = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                try Task.checkCancellation()
                if strict { throw MediaError.exportFailed("The sound “\(sound.title)” is missing or can't be read. Remove it or add it again, then export.") }
                continue
            }
            let volume = AVMutableAudioMixInputParameters(track: out)
            volume.setVolume(Float(sound.volume), at: .zero)
            var at = sound.kind == .music ? CMTime.zero : time(plan.output(at: sound.start))
            repeat {
                let length = min(range.duration, cursor - at)
                guard length > .zero else { break }
                try out.insertTimeRange(CMTimeRange(start: range.start, duration: length), of: track, at: at)
                at = at + length
            } while sound.kind == .music && at < cursor
            withExtendedLifetime(asset) {}
            if sound.kind == .music, finish.duckMusic == true {
                let fadeStart = cursor.seconds > 2 ? cursor.seconds - 1 : cursor.seconds
                let full = Float(sound.volume), low = Float(sound.volume * 0.25), down = 0.15, up = 0.3
                // Short gaps stay low, and every change is a slope, so the music never pumps or clicks.
                var talking: [Span] = []
                for span in windows where span.start < fadeStart {
                    if let last = talking.last, span.start - last.end < down + up + 0.2 { talking[talking.count - 1].end = max(last.end, span.end) }
                    else { talking.append(span) }
                }
                for span in talking {
                    let from = max(0, span.start - down)
                    if span.start - from > 0.01 { volume.setVolumeRamp(fromStartVolume: full, toEndVolume: low, timeRange: CMTimeRange(start: time(from), end: time(span.start))) }
                    else { volume.setVolume(low, at: time(span.start)) }
                    if span.end + up < fadeStart { volume.setVolumeRamp(fromStartVolume: low, toEndVolume: full, timeRange: CMTimeRange(start: time(span.end), duration: time(up))) }
                }
                if cursor.seconds > 2 {
                    let reduced = talking.last.map { $0.end + up >= fadeStart } ?? false
                    volume.setVolumeRamp(fromStartVolume: reduced ? low : Float(sound.volume), toEndVolume: 0,
                                         timeRange: CMTimeRange(start: cursor - time(1), duration: time(1)))
                }
            } else if sound.kind == .music, cursor.seconds > 2 {
                volume.setVolumeRamp(fromStartVolume: Float(sound.volume), toEndVolume: 0, timeRange: CMTimeRange(start: cursor - time(1), duration: time(1)))
            }
            volumes.append(volume)
        }
        // Anything a rounding hair past the last picture has nothing to show, and then the system refuses to save the whole video.
        if composition.duration > cursor { composition.removeTimeRange(CMTimeRange(start: cursor, end: composition.duration)) }
        let mix = AVMutableAudioMix()
        mix.inputParameters = volumes

        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = FrameCompositor.self
        video.instructions = instructions
        video.renderSize = size
        video.frameDuration = CMTime(value: 1000, timescale: CMTimeScale(((template != nil ? 30 : main.info.fps) * 1000).rounded()))
        // iPhone HDR comes out as ordinary color, which looks the same in every app.
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return CutVideo(asset: composition, mix: mix, video: video, duration: cursor.seconds, size: size)
    }

    /// The part of a track that has pictures. Trimmed files often start with an empty stretch that still counts as track time.
    private static func shown(_ track: AVAssetTrack) async throws -> CMTimeRange {
        let filled = try await track.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.target)
        guard let first = filled.first else { return try await track.load(.timeRange) }
        return filled.dropFirst().reduce(first) { $0.union($1) }
    }

    @MainActor public func item() -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.audioMix = mix
        item.videoComposition = video
        item.audioTimePitchAlgorithm = .spectral // faster speech keeps its own pitch
        return item
    }

    public func export(to url: URL, segment: Range<Double>? = nil, onProgress: @Sendable @escaping (Double) -> Void) async throws {
        let large = min(size.width, size.height) > 1080
        guard let session = AVAssetExportSession(asset: asset, presetName: large ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality) else {
            throw MediaError.exportFailed("This video can't be exported on this device.")
        }
        session.audioMix = mix
        if let segment {
            let start = CMTime(seconds: segment.lowerBound, preferredTimescale: 48000)
            let end = CMTime(seconds: segment.upperBound, preferredTimescale: 48000)
            session.timeRange = CMTimeRange(start: start, end: end)
        }
        session.videoComposition = video
        session.audioTimePitchAlgorithm = .spectral
        session.shouldOptimizeForNetworkUse = true
        session.outputFileType = .mp4
        if let need = try? await session.estimatedOutputFileLengthInBytes, need > 0,
           let free = try? FileManager.default.attributesOfFileSystem(forPath: url.deletingLastPathComponent().path)[.systemFreeSize] as? NSNumber,
           free.int64Value < need + 32 * 1024 * 1024 {
            throw MediaError.exportFailed("It needs about \(ByteCountFormatter.string(fromByteCount: need, countStyle: .file)) free. Make some room and try again.")
        }
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: url)
        let states = session.states(updateInterval: 0.2)
        let watch = Task {
            for await state in states {
                if case .exporting(let progress) = state { onProgress(progress.fractionCompleted) }
            }
        }
        defer { watch.cancel() }
        do {
            try await session.export(to: url, as: .mp4)
            try Task.checkCancellation()
            let expected = segment.map { $0.upperBound - $0.lowerBound } ?? duration
            try await Media.verifyMovie(url, expected: expected)
        }
        catch is CancellationError { throw CancellationError() }
        catch {
            if Task.isCancelled { throw CancellationError() }
            // The room can run out on the way, long after the check above.
            throw MediaError.exportFailed(error.isOutOfSpace ? "There isn't enough free space. Make some room and try again." : error.localizedDescription)
        }
    }
}

/// Turns, crops, zooms and colors one clip's frames.
struct Placing: Sendable {
    var turn: CGAffineTransform
    var size: CGSize
    var zoom: Double
    var focus: CGPoint
    var finish: Finish

    /// Turned the right way up and colored, in its own shape.
    func upright(_ raw: CIImage) -> CIImage {
        let image = straight(raw)
        return colored(finish.mirror ? image.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: image.extent.width, ty: 0)) : image)
    }

    private func straight(_ raw: CIImage) -> CIImage {
        // A track's turn is written for pictures that grow downward; Core Image grows upward.
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        var image = raw.transformed(by: flip.concatenating(turn).concatenating(flip))
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        return image
    }

    func colored(_ image: CIImage) -> CIImage {
        guard !finish.hasPlainColor else { return image }
        func bent(_ image: CIImage, _ curve: [Double], red: Double = 1, blue: Double = 1) -> CIImage {
            func vector(_ gain: Double) -> CIVector { CIVector(x: curve[0] * gain, y: curve[1] * gain, z: curve[2] * gain, w: curve[3] * gain) }
            return image.applyingFilter("CIColorPolynomial", parameters: ["inputRedCoefficients": vector(red), "inputGreenCoefficients": vector(1), "inputBlueCoefficients": vector(blue), "inputAlphaCoefficients": CIVector(x: 0, y: 1, z: 0, w: 0)])
        }
        func held(_ dial: Double) -> Double { min(1, max(-1, dial)) }
        var image = image
        // More light lifts the middle and leaves black black, as a longer exposure would. The same amount added everywhere is a gray haze.
        let light = held(finish.brightness / 0.2), warm = held(finish.warmth), punch = held((finish.contrast - 1) / 0.25)
        if light != 0 || warm != 0 {
            image = bent(image, light >= 0 ? [0, 1 + 2 * light, -3 * light, light] : [0, pow(2, 1.6 * light), 0, 0], red: pow(2, 0.4 * warm), blue: pow(2, -0.6 * warm))
        }
        if punch != 0 {
            // The curve turns back down past white, so nothing may be brighter than that.
            let eye = image.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorClamp")
            image = bent(eye, [0, 1 - punch, 3 * punch, -2 * punch]).applyingFilter("CISRGBToneCurveToLinear")
        }
        return finish.saturation == 1 ? image : image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: finish.saturation])
    }

    func place(_ raw: CIImage) -> CIImage {
        var image = straight(raw)
        let width = image.extent.width, height = image.extent.height
        let base = finish.whole ? min(size.width / width, size.height / height) : max(size.width / width, size.height / height)
        func offset(_ length: Double, _ room: Double, _ point: Double) -> Double {
            func held(_ at: Double, _ scale: Double) -> Double {
                let long = length * scale
                return long <= room ? (room - long) / 2 : min(0, max(room - long, at))
            }
            let still = held(room / 2 - point * length * base, base)
            return held(still + point * length * base - point * length * base * zoom, base * zoom)
        }
        let x = offset(width, size.width, focus.x), y = offset(height, size.height, 1 - focus.y)
        image = image.transformed(by: CGAffineTransform(scaleX: base * zoom, y: base * zoom).concatenating(CGAffineTransform(translationX: x, y: y)))
        if finish.mirror { image = image.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0)) }
        return colored(image).composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)))
    }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let track: CMPersistentTrackID
    let layers: [CMPersistentTrackID]
    let render: @Sendable (CIImage, [CMPersistentTrackID: CIImage], Double) -> CIImage

    init(track: CMPersistentTrackID, layers: [CMPersistentTrackID], range: CMTimeRange, render: @escaping @Sendable (CIImage, [CMPersistentTrackID: CIImage], Double) -> CIImage) {
        self.track = track; timeRange = range; self.render = render
        self.layers = layers
        requiredSourceTrackIDs = ([track] + layers).map { NSNumber(value: $0) }
    }
}

final class FrameCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    private let queue = DispatchQueue(label: "keel.frames")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let color = CGColorSpace(name: CGColorSpace.itur_709)!
    private var last: (track: CMPersistentTrackID, frame: CVPixelBuffer)?

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? FrameInstruction, let out = request.renderContext.newPixelBuffer() else {
                    return request.finish(with: MediaError.unreadable)
                }
                // One missing frame must not lose the whole video: hold the last one, or show black.
                if let frame = request.sourceFrame(byTrackID: instruction.track) { last = (instruction.track, frame) }
                let size = request.renderContext.size
                let source = last?.track == instruction.track ? last.map { CIImage(cvPixelBuffer: $0.frame, options: [.colorSpace: color]) } : nil
                var extra: [CMPersistentTrackID: CIImage] = [:]
                for id in instruction.layers {
                    if let buffer = request.sourceFrame(byTrackID: id) {
                        extra[id] = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: color])
                    }
                }
                let image = instruction.render(source ?? CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)), extra, request.compositionTime.seconds)
                context.render(image, to: out, bounds: CGRect(origin: .zero, size: request.renderContext.size), colorSpace: color)
                request.finish(withComposedVideoFrame: out)
            }
        }
    }
}

private func portraitBackground(_ frame: CIImage, replace: Bool) -> CIImage {
    let request = VNGeneratePersonSegmentationRequest()
    request.qualityLevel = .fast
    request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    guard (try? VNImageRequestHandler(ciImage: frame, options: [:]).perform([request])) != nil,
          let buffer = request.results?.first?.pixelBuffer, showsSomeone(buffer) else { return frame }
    return keep(CIImage(cvPixelBuffer: buffer), of: frame, replace: replace)
}

/// Keeps the picture where the mask is white. Behind it goes black or a blur.
func keep(_ mask: CIImage, of frame: CIImage, replace: Bool) -> CIImage {
    let scaled = mask.transformed(by: CGAffineTransform(scaleX: frame.extent.width / mask.extent.width,
                                                       y: frame.extent.height / mask.extent.height))
    let blurred = replace ? CIImage(color: .black).cropped(to: frame.extent) : frame.clampedToExtent().applyingGaussianBlur(sigma: frame.extent.width * 0.015).cropped(to: frame.extent)
    return frame.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: blurred, kCIInputMaskImageKey: scaled])
}

/// False on a shot without a person, like a product close-up, which would otherwise turn all black or all blurred.
func showsSomeone(_ mask: CVPixelBuffer) -> Bool {
    CVPixelBufferLockBaseAddress(mask, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(mask) else { return false }
    let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    var sure = 0, seen = 0
    for y in stride(from: 0, to: height, by: 4) {
        for x in stride(from: 0, to: width, by: 4) { seen += 1; if bytes[y * row + x] > 127 { sure += 1 } }
    }
    return sure * 100 >= seen
}
