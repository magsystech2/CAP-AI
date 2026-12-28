@preconcurrency import AVFoundation
import Speech

public enum MediaError: LocalizedError {
    case noVideo, noSound, tooShort, tooLong, tooLongTogether, unreadable, exportFailed(String)
    public var errorDescription: String? {
        switch self {
        case .noVideo: "This file has no video in it. Choose a video instead."
        case .noSound: "This video has no sound, so there is nothing to cut."
        case .tooShort: "This video is only a single moment, too short to cut. Choose a longer one."
        case .tooLongTogether: "A project can hold up to 60 minutes. Trim a clip in Photos, or start another project."
        case .tooLong: "LineCut cuts videos up to 60 minutes. Trim this one in Photos and try again."
        case .unreadable: "LineCut couldn't read this video. Try saving it to Photos again first."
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
        let (size, turn, fps, range, shortest) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate, .timeRange, .minFrameDuration)
        let duration = min(try await asset.load(.duration).seconds, range.end.seconds)
        guard duration.isFinite, duration > 0 else { throw MediaError.unreadable }
        guard duration >= 0.1 else { throw MediaError.tooShort }
        guard duration <= limit else { throw MediaError.tooLong }
        let shown = CGRect(origin: .zero, size: size).applying(turn)
        return SourceInfo(duration: duration, width: abs(shown.width), height: abs(shown.height),
                          fps: steady(Double(fps), shortest: shortest.seconds))
    }

    /// Joining films leaves a few frames double-counted, so 30 can be reported as 29.56. Cuts have to land on real frames,
    /// so an odd rate gives way to the usual one its shortest frame points to.
    static func steady(_ fps: Double, shortest: Double) -> Double {
        guard fps > 1 else { return 30 }
        let usual = [23.976, 24, 25, 29.97, 30, 50, 59.94, 60]
        guard !usual.contains(where: { abs($0 - fps) < 0.1 }), shortest > 0,
              let real = usual.min(by: { abs($0 - 1 / shortest) < abs($1 - 1 / shortest) }),
              abs(real - 1 / shortest) < 0.1, abs(real - fps) / real < 0.15 else { return min(60, fps) }
        return real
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
    /// The older model leaves "um" and "uh" out of its text, so LineCut can't mark them.
    public var hearsFillers: Bool
}

public enum Transcriber {
    /// Words from Apple's on-device models. Nil when this device has none, so the cut falls back to pauses.
    public static func words(_ pcm: [Float], language: String = "en-US", onDownload: @Sendable @escaping (Double) -> Void = { _ in }) async throws -> Heard? {
        let requested = Locale(identifier: language)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.alternativeTranscriptions], attributeOptions: [.audioTimeRange])
            return Heard(words: try await run(module, module.results, pcm, onDownload) { fuller($0.text, $0.alternatives) }, hearsFillers: true)
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return Heard(words: try await run(module, module.results, pcm, onDownload) { $0.text }, hearsFillers: false)
        }
        return nil
    }

    /// The model's first guess often skips a soft "uh" that its other guesses have. One of those is used
    /// only when every other word is the same.
    static func fuller(_ best: AttributedString, _ others: [AttributedString]) -> AttributedString {
        func split(_ text: AttributedString) -> (words: [String], fillers: Int) {
            let all = String(text.characters).split(whereSeparator: \.isWhitespace).map { WordTimes.plain(String($0)) }.filter { !$0.isEmpty }
            let words = all.filter { !WordTimes.fillers.contains($0) }
            return (words, all.count - words.count)
        }
        let first = split(best)
        var pick = best, most = first.fillers
        for other in others where other.runs.allSatisfy({ $0.audioTimeRange != nil || other[$0.range].characters.allSatisfy(\.isWhitespace) }) {
            let next = split(other)
            if next.fillers > most, !next.words.isEmpty, next.words == first.words { (pick, most) = (other, next.fillers) }
        }
        return pick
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

/// What was heard in a video of any length.
public struct Reading: Sendable {
    public var take: Take
    /// False when no part of it could be read as words.
    public var recognized: Bool
    public var hearsFillers: Bool
}

extension Media {
    /// Long takes are read in parts of about five minutes, so an hour never sits in memory.
    static let part = 300.0

    /// Reads `duration` seconds from `start` on. The times in the answer count from there.
    public static func read(_ asset: AVURLAsset, from start: Double = 0, duration: Double, language: String = "en-US",
                            onPart: @Sendable (Int, Int) async -> Void = { _, _ in },
                            onDownload: @Sendable @escaping (Double) -> Void = { _ in }) async throws -> Reading {
        try await read(asset, from: start, duration: duration, language: language, part: part, onPart: onPart) {
            try await Transcriber.words($0, language: language, onDownload: onDownload)
        }
    }

    /// Hears one part twice before giving up on it, because a hiccup shouldn't cost five minutes of words.
    /// Nothing heard without a failure means that this device can't read speech at all.
    private static func hear(_ samples: [Float], with ears: @Sendable ([Float]) async throws -> Heard?) async throws -> (heard: Heard?, failed: Bool) {
        for _ in 0..<2 {
            do { return (try await ears(samples), false) } catch { try Task.checkCancellation() }
        }
        return (nil, true)
    }

    static func read(_ asset: AVURLAsset, from start: Double = 0, duration: Double, language: String, part: Double,
                     onPart: @Sendable (Int, Int) async -> Void = { _, _ in },
                     ears: @Sendable ([Float]) async throws -> Heard?) async throws -> Reading {
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
            return Reading(take: .silent(duration), recognized: false, hearsFillers: false)
        }
        let english = language.hasPrefix("en")
        var take = Take(words: [], duration: 0), recognized = false, fillers = true
        var at = 0.0, number = 0
        while duration - at > 0.001 {
            let left = duration - at, last = left <= part * 1.1
            number += 1
            await onPart(number, last ? number : number - 1 + Int((left / (part * 0.95)).rounded(.up)))
            var samples = try await pcm(asset, duration: last ? left : part, offset: start + at)
            if !last { samples.removeLast(samples.count - quietest(samples)) }
            let (heard, failed) = try await hear(samples, with: ears)
            try Task.checkCancellation()
            let raw = heard?.words ?? []
            let copy = await SpokenCopy.make(raw.map(\.text), language: language)
            try Task.checkCancellation()
            var next = WordTimes.take(raw: raw, pcm: samples, rate: rate, copy: copy)
            if last { next.duration = left }
            // A silent part has no words to miss.
            if failed, next.words.contains(where: { $0.kind == .sound }) { next.unread = [Span(0, next.duration)] }
            take.join(next)
            if let heard { recognized = true; fillers = fillers && heard.hearsFillers }
            at += next.duration
        }
        take.duration = duration
        // Without any words at all there is nothing to fill in. The whole video can be read again.
        take.unread = recognized ? Span.joined(take.unread ?? []) : nil
        if take.words.allSatisfy({ $0.kind == .pause }) { take = .silent(duration) }
        // The filler list and the retake rules are English. "Er" is a real word in German.
        if english { take.words = WordTimes.markRetakes(take.words) }
        else { for index in take.words.indices where take.words[index].auto == .filler || take.words[index].auto == .retake { take.words[index].auto = nil } }
        return Reading(take: take, recognized: recognized, hearsFillers: recognized && fillers && english)
    }

    /// The middle of the quietest 0.3 seconds near the end, where a long take can be parted without splitting a word.
    static func quietest(_ samples: [Float]) -> Int {
        let step = Int(rate * 0.05), wide = 6
        let from = max(0, samples.count - Int(rate * 30))
        let levels = stride(from: from, to: samples.count - step, by: step).map { start in samples[start..<start + step].reduce(Float(0)) { $0 + $1 * $1 } }
        guard levels.count > wide else { return samples.count }
        var best = 0, least = Float.infinity
        for index in 0...(levels.count - wide) {
            let sum = levels[index..<index + wide].reduce(0, +)
            if sum <= least { least = sum; best = index }
        }
        return from + (best + wide / 2) * step
    }
}

extension Media {
    /// Source audio envelope at 20 Hz. Decode in bounded windows off the UI actor.
    public static func waveform(url: URL, duration: Double) async -> [Float] {
        let asset = AVURLAsset(url: url)
        var peaks: [Float] = []
        let bins = Int(rate / 20)
        for offset in stride(from: 0.0, to: duration, by: 30.0) {
            guard !Task.isCancelled,
                  let samples = try? await pcm(asset, duration: min(30, duration - offset), offset: offset) else { return [] }
            for start in stride(from: 0, to: samples.count, by: bins) {
                let window = samples[start..<min(start + bins, samples.count)]
                let peak = window.reduce(Float(0)) { max($0, abs($1)) }
                peaks.append(min(1, peak.squareRoot()))
            }
        }
        return peaks
    }
}

extension Media {
    /// Analysis is on the speech downmix, not an intersample or loudness meter.
    public static func speechPeak(url: URL, duration: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        var peak: Float = 0
        for t in stride(from: 0.0, to: duration, by: 15) {
            try Task.checkCancellation()
            let samples = try await pcm(asset, duration: min(15, duration - t), offset: t)
            peak = samples.reduce(peak) { max($0, abs($1)) }
        }
        return Double(peak)
    }

    static func verifyMovie(_ url: URL, expected: Double) async throws {
        let movie = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await movie.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
        let length = try await track.load(.timeRange).duration.seconds
        guard length.isFinite, length > 0, abs(length - expected) < 0.15 else {
            throw MediaError.exportFailed("Rendered video length differs from the edit. Check your cut and try again.")
        }
    }
}
