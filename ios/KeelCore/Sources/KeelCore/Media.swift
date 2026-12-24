@preconcurrency import AVFoundation
import Speech

public enum MediaError: LocalizedError {
    case noVideo, noSound, tooLong, unreadable, exportFailed(String)
    public var errorDescription: String? {
        switch self {
        case .noVideo: "This file has no video in it. Choose a video instead."
        case .noSound: "This video has no sound, so there is nothing to cut."
        case .tooLong: "CapAI cuts videos up to 60 minutes. Trim this one in Photos and try again."
        case .unreadable: "CapAI couldn't read this video. Try saving it to Photos again first."
        case .exportFailed(let why): "The video couldn't be saved. \(why)"
        }
    }
}

public struct SourceInfo: Codable, Equatable, Sendable {
    public var duration: Double
    public var width: Double
    public var height: Double
    public var fps: Double
}

public enum Media {
    public static let rate = 16000.0
    public static let limit = 3600.0

    public static func info(_ asset: AVURLAsset) async throws -> SourceInfo {
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
        let (size, turn, fps, range) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate, .timeRange)
        let duration = min(try await asset.load(.duration).seconds, range.end.seconds)
        guard duration.isFinite, duration > 0 else { throw MediaError.unreadable }
        guard duration <= limit else { throw MediaError.tooLong }
        let shown = CGRect(origin: .zero, size: size).applying(turn)
        return SourceInfo(duration: duration, width: abs(shown.width), height: abs(shown.height),
                          fps: fps > 1 ? min(60, Double(fps)) : 30)
    }

    /// 16 kHz mono on the video's own clock: a late sound track is padded with silence.
    public static func pcm(_ asset: AVURLAsset, duration: Double, offset: Double = 0) async throws -> [Float] {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw MediaError.noSound }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: offset, preferredTimescale: 16000),
                                       duration: CMTime(seconds: duration, preferredTimescale: 16000))
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw MediaError.unreadable }
        var out: [Float] = []
        out.reserveCapacity(Int(duration * rate))
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let at = Int(((buffer.presentationTimeStamp.seconds - offset) * rate).rounded())
            guard at <= Int(duration * rate) else { continue }
            if at > out.count { out.append(contentsOf: repeatElement(0, count: at - out.count)) }
            guard let block = buffer.dataBuffer else { continue }
            var chunk = [Float](repeating: 0, count: block.dataLength / 4)
            try chunk.withUnsafeMutableBytes { try block.copyDataBytes(to: $0) }
            out.append(contentsOf: chunk.dropFirst(max(0, out.count - at)))
        }
        guard reader.status == .completed else { throw MediaError.unreadable }
        let total = Int(duration * rate)
        if out.count > total { out.removeLast(out.count - total) }
        else { out.append(contentsOf: repeatElement(0, count: total - out.count)) }
        return out
    }
}

public struct Heard: Sendable {
    public var words: [RawWord]
    /// The older model leaves "um" and "uh" out of its text, so CapAI can't mark them.
    public var hearsFillers: Bool
}

public enum Transcriber {
    /// Words from Apple's on-device models. Nil when this device has none, so the cut falls back to pauses.
    public static func words(_ pcm: [Float], language: String = "en-US", onDownload: @Sendable @escaping (Double) -> Void = { _ in }) async throws -> Heard? {
        let requested = Locale(identifier: language)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return Heard(words: try await run(module, module.results, pcm, onDownload) { $0.text }, hearsFillers: true)
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return Heard(words: try await run(module, module.results, pcm, onDownload) { $0.text }, hearsFillers: false)
        }
        return nil
    }

    private static func run<Results: AsyncSequence & Sendable>(
        _ module: any SpeechModule, _ results: Results, _ pcm: [Float],
        _ onDownload: @Sendable @escaping (Double) -> Void, text: @Sendable @escaping (Results.Element) -> AttributedString
    ) async throws -> [RawWord] {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            let watch = Task {
                while !Task.isCancelled {
                    onDownload(request.progress.fractionCompleted)
                    try await Task.sleep(for: .milliseconds(300))
                }
            }
            defer { watch.cancel() }
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw MediaError.unreadable }
        let analyzer = SpeechAnalyzer(modules: [module])
        let collect = Task {
            var out: [RawWord] = []
            for try await result in results { add(text(result), to: &out) }
            return out
        }
        do {
            let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
            // The analyzer loses most of a long take when it arrives as one buffer, so it gets five seconds at a time.
            let piece = Int(Media.rate) * 5
            for start in stride(from: 0, to: pcm.count, by: piece) {
                try Task.checkCancellation()
                feed.yield(AnalyzerInput(buffer: try convert(Array(pcm[start..<min(pcm.count, start + piece)]), to: format)))
            }
            feed.finish()
            if let last = try await analyzer.analyzeSequence(stream) { try await analyzer.finalizeAndFinish(through: last) }
            else { await analyzer.cancelAndFinishNow() }
        } catch {
            collect.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return try await collect.value
    }

    private static func add(_ text: AttributedString, to out: inout [RawWord]) {
        for run in text.runs {
            guard let range = run.audioTimeRange else { continue }
            let piece = String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if piece.isEmpty { continue }
            if WordTimes.plain(piece).isEmpty { if !out.isEmpty { out[out.count - 1].text += piece }; continue }
            let parts = piece.split(separator: " ").map(String.init)
            let step = range.duration.seconds / Double(parts.count)
            for (index, part) in parts.enumerated() {
                let start = range.start.seconds + step * Double(index)
                out.append(RawWord(part, start, start + step))
            }
        }
    }

    private static func convert(_ pcm: [Float], to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let plain = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Media.rate, channels: 1, interleaved: false)!
        guard !pcm.isEmpty, let source = AVAudioPCMBuffer(pcmFormat: plain, frameCapacity: AVAudioFrameCount(pcm.count)) else { throw MediaError.unreadable }
        source.frameLength = AVAudioFrameCount(pcm.count)
        pcm.withUnsafeBufferPointer { source.floatChannelData![0].update(from: $0.baseAddress!, count: pcm.count) }
        if format == plain { return source }
        let frames = AVAudioFrameCount(Double(pcm.count) * format.sampleRate / Media.rate) + 1024
        guard let converter = AVAudioConverter(from: plain, to: format), let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw MediaError.unreadable }
        var given = false
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            status.pointee = given ? .endOfStream : .haveData
            defer { given = true }
            return given ? nil : source
        }
        if let failure { throw failure }
        return out
    }
}

extension Media {
    public static func section(_ asset: AVURLAsset, offset: Double, duration: Double, language: String,
                               progress: @Sendable @escaping (Double) -> Void) async throws -> (take: Take, recognized: Bool, fillers: Bool) {
        let samples = try await pcm(asset, duration: duration, offset: offset)
        try Task.checkCancellation()
        let heard = try? await Transcriber.words(samples, language: language, onDownload: progress)
        try Task.checkCancellation()
        var take = WordTimes.take(raw: heard?.words ?? [], pcm: samples, rate: rate)
        take.duration = duration
        if take.words.isEmpty || take.words.allSatisfy({ $0.kind == .pause }) { take = .silent(duration) }
        if !language.hasPrefix("en") {
            for i in take.words.indices where take.words[i].auto == .filler || take.words[i].auto == .retake {
                take.words[i].auto = nil
            }
        }
        return (take, heard != nil, heard?.hearsFillers == true && language.hasPrefix("en"))
    }
}
