@preconcurrency import AVFoundation
import CoreImage

/// The cut as something that plays or exports. Built from one plan on the untouched originals.
public struct CutVideo: @unchecked Sendable {
    public let asset: AVComposition
    public let mix: AVAudioMix
    public let video: AVVideoComposition
    public let duration: Double
    public let size: CGSize

    public static func build(_ project: Project, plan: CutPlan, folder: URL, painter: CaptionPainter, finish: Finish, sounds: [Sound] = [], shortSide: Double) async throws -> CutVideo {
        guard let main = project.clips.first else { throw MediaError.unreadable }
        let composition = AVMutableComposition()
        let clock: CMTimeScale = 48000
        func time(_ seconds: Double) -> CMTime { CMTime(value: CMTimeValue((seconds * Double(clock)).rounded()), timescale: clock) }

        // A track does not keep its asset alive, and inserting from a lost asset fails.
        struct Source { var asset: AVURLAsset; var picture: AVAssetTrack; var sound: AVAssetTrack; var heard: CMTimeRange; var seen: CMTimeRange; var turn: CGAffineTransform
                        var videoOut: AVMutableCompositionTrack; var audioOut: AVMutableCompositionTrack; var volume: AVMutableAudioMixInputParameters }
        var sources: [Int: Source] = [:]
        for index in Set(plan.pieces.map(\.clip)) {
            let asset = AVURLAsset(url: folder.appending(path: project.clips[index].file), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let picture = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
            guard let sound = try await asset.loadTracks(withMediaType: .audio).first else { throw MediaError.noSound }
            guard let videoOut = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let audioOut = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MediaError.unreadable }
            sources[index] = Source(asset: asset, picture: picture, sound: sound, heard: try await sound.load(.timeRange), seen: try await shown(picture), turn: try await picture.load(.preferredTransform),
                                    videoOut: videoOut, audioOut: audioOut, volume: AVMutableAudioMixInputParameters(track: audioOut))
        }

        // The frame everything is drawn into.
        let ratio = finish.shape.ratio ?? main.info.width / main.info.height
        let short = min(shortSide, min(main.info.width, main.info.height))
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

        var cursor = CMTime.zero, played = 0.0
        var instructions: [FrameInstruction] = []
        var zoomed = false, lastLength = 0.0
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
            if !audible.isEmpty {
                // Sound that starts late keeps its place, so a speed change moves it exactly as far as the picture.
                let at = cursor + time((audible.start - range.start).seconds / plan.speed)
                try source.audioOut.insertTimeRange(audible, of: source.sound, at: at)
                if target != range.duration {
                    source.audioOut.scaleTimeRange(CMTimeRange(start: at, duration: audible.duration), toDuration: time(audible.duration.seconds / plan.speed))
                }
            }
            if target != range.duration, filled > .zero {
                source.videoOut.scaleTimeRange(CMTimeRange(start: cursor, duration: filled), toDuration: filled == range.duration ? target : time(filled.seconds / plan.speed))
            }

            // Two short dips at a join hide clicks without changing any length.
            let level = Float(spoken.contains { $0.start < end.seconds - 0.05 && $0.end > cursor.seconds + 0.05 } ? 0.2 : 1)
            if index > 0 { source.volume.setVolumeRamp(fromStartVolume: 0, toEndVolume: level, timeRange: CMTimeRange(start: cursor, duration: fade)) }
            else { source.volume.setVolume(level, at: .zero) }
            if index + 1 < plan.pieces.count { source.volume.setVolumeRamp(fromStartVolume: level, toEndVolume: 0, timeRange: CMTimeRange(start: end - fade, duration: fade)) }

            // The picture steps in and out at cuts, but never on a flash of a shot.
            let wasNear = zoomed
            if index > 0, lastLength >= 1 { zoomed.toggle() }
            lastLength = piece.span.length
            let near = zoomed, began = cursor.seconds, shot = end.seconds - cursor.seconds
            let placed = Placing(turn: source.turn, size: size, zoom: 1, focus: CGPoint(x: clip.focusX, y: clip.focusY), finish: finish)
            instructions.append(FrameInstruction(track: source.videoOut.trackID, range: CMTimeRange(start: cursor, end: end)) { frame, now in
                var placed = placed
                placed.zoom = finish.scale(near: near, wasNear: wasNear, at: now - began, length: shot)
                return painter.paint(placed.place(frame), at: now, size: size).cropped(to: CGRect(origin: .zero, size: size))
            })
            cursor = end
        }
        withExtendedLifetime(sources) {}
        guard cursor > .zero else { throw MediaError.exportFailed("Everything is cut. Bring back a word first.") }

        var volumes = sources.values.map(\.volume)
        for sound in sounds {
            let asset = AVURLAsset(url: folder.appending(path: sound.file))
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let range = try? await track.load(.timeRange), range.duration > .zero,
                  let out = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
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
            if sound.kind == .music, cursor.seconds > 2 {
                volume.setVolumeRamp(fromStartVolume: Float(sound.volume), toEndVolume: 0, timeRange: CMTimeRange(start: cursor - time(1), duration: time(1)))
            }
            volumes.append(volume)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = volumes

        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = FrameCompositor.self
        video.instructions = instructions
        video.renderSize = size
        video.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((main.info.fps * 1000).rounded()))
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

    public func item() -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.audioMix = mix
        item.videoComposition = video
        item.audioTimePitchAlgorithm = .spectral // faster speech keeps its own pitch
        return item
    }

    public func export(to url: URL, onProgress: @Sendable @escaping (Double) -> Void) async throws {
        let large = min(size.width, size.height) > 1080
        guard let session = AVAssetExportSession(asset: asset, presetName: large ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality) else {
            throw MediaError.exportFailed("This video can't be exported on this device.")
        }
        session.audioMix = mix
        session.videoComposition = video
        session.audioTimePitchAlgorithm = .spectral
        session.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: url)
        let watch = Task {
            for await state in session.states(updateInterval: 0.2) {
                if case .exporting(let progress) = state { onProgress(progress.fractionCompleted) }
            }
        }
        defer { watch.cancel() }
        do { try await session.export(to: url, as: .mp4) }
        catch is CancellationError { throw CancellationError() }
        catch { throw Task.isCancelled ? CancellationError() : MediaError.exportFailed(error.localizedDescription) }
    }
}

/// Turns, crops, zooms and colors one clip's frames.
struct Placing: Sendable {
    var turn: CGAffineTransform
    var size: CGSize
    var zoom: Double
    var focus: CGPoint
    var finish: Finish

    func place(_ raw: CIImage) -> CIImage {
        // A track's turn is written for pictures that grow downward; Core Image grows upward.
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        var image = raw.transformed(by: flip.concatenating(turn).concatenating(flip))
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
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
        if finish.brightness != 0 || finish.contrast != 1 || finish.saturation != 1 {
            image = image.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: finish.brightness, kCIInputContrastKey: finish.contrast, kCIInputSaturationKey: finish.saturation])
        }
        return image.composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)))
    }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let track: CMPersistentTrackID
    let render: @Sendable (CIImage, Double) -> CIImage

    init(track: CMPersistentTrackID, range: CMTimeRange, render: @escaping @Sendable (CIImage, Double) -> CIImage) {
        self.track = track; timeRange = range; self.render = render
        requiredSourceTrackIDs = [NSNumber(value: track)]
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
                let image = instruction.render(source ?? CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)), request.compositionTime.seconds)
                context.render(image, to: out, bounds: CGRect(origin: .zero, size: request.renderContext.size), colorSpace: color)
                request.finish(withComposedVideoFrame: out)
            }
        }
    }
}
