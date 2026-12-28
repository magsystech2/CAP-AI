@preconcurrency import AVFoundation
import Accelerate

/// The same words said by the device's own voice, which knows exactly when each one starts.
/// Lining a recording up with it finds word edges far more closely than speech recognition reports them.
public struct SpokenCopy: Sendable {
    var pcm: [Float]
    /// When each word starts in the copy. Nil where the voice didn't say.
    var starts: [Double?]

    @MainActor static func make(_ words: [String], language: String) async -> SpokenCopy? {
        guard words.count > 1, let voice = AVSpeechSynthesisVoice(language: language) else { return nil }
        return await Speaker().say(words, voice)
    }
}

/// Nothing is played aloud. The voice writes into memory.
@MainActor private final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let voice = AVSpeechSynthesizer()
    private var pcm: [Float] = [], marks: [(at: Int, sample: Int)] = [], rate = 0.0
    private var waiting: CheckedContinuation<Void, Never>?

    func say(_ words: [String], _ who: AVSpeechSynthesisVoice) async -> SpokenCopy? {
        var text = "", places: [Range<Int>] = []
        for word in words {
            if !text.isEmpty { text += " " }
            let from = text.utf16.count
            text += word
            places.append(from..<text.utf16.count)
        }
        let line = AVSpeechUtterance(string: text)
        line.voice = who
        voice.delegate = self
        // It makes speech many times faster than it is spoken. If it stalls, the recording keeps the times it had.
        let limit = Task { [weak self] in
            try await Task.sleep(for: .seconds(15 + Double(words.count) / 20))
            self?.finish()
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiting in
                self.waiting = waiting
                if Task.isCancelled { return finish() }
                voice.write(line, toBufferCallback: { @Sendable [weak self] buffer in
                    guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return }
                    let count = Int(buffer.frameLength), rate = buffer.format.sampleRate
                    var part = [Float](repeating: 0, count: count)
                    if let from = buffer.floatChannelData { for index in 0..<count { part[index] = from[0][index] } }
                    else if let from = buffer.int16ChannelData { for index in 0..<count { part[index] = Float(from[0][index]) / 32768 } }
                    else { return }
                    let sound = part, size = Int(buffer.format.streamDescription.pointee.mBytesPerFrame)
                    DispatchQueue.main.async { [weak self] in self?.pcm += sound; self?.rate = rate; self?.size = size }
                }, toMarkerCallback: { @Sendable [weak self] found in
                    let new = found.filter { $0.mark == .word }.map { (at: $0.textRange.location, sample: Int($0.byteSampleOffset)) }
                    DispatchQueue.main.async { [weak self] in self?.marks += new }
                })
            }
        } onCancel: { Task { @MainActor [weak self] in self?.finish() } }
        limit.cancel()
        guard !Task.isCancelled, rate > 0, size > 0, !marks.isEmpty else { return nil }
        var starts = [Double?](repeating: nil, count: words.count)
        for mark in marks {
            guard let index = places.firstIndex(where: { $0.contains(mark.at) }), starts[index] == nil else { continue }
            starts[index] = Double(mark.sample / size) / rate
        }
        guard starts.count(where: { $0 != nil }) * 10 >= words.count * 6 else { return nil }
        return SpokenCopy(pcm: resampled(), starts: starts)
    }
    private var size = 0

    private func finish() {
        voice.stopSpeaking(at: .immediate)
        waiting?.resume()
        waiting = nil
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.finish() } // after the last sound has been handed over
    }

    private func resampled() -> [Float] {
        let step = rate / Media.rate, count = Int(Double(pcm.count) / step)
        guard step != 1 else { return pcm }
        return (0..<max(0, count - 1)).map { index in
            let at = Double(index) * step, low = Int(at), part = Float(at - Double(low))
            return low + 1 < pcm.count ? pcm[low] * (1 - part) + pcm[low + 1] * part : 0
        }
    }
}

/// What speech sounds like, a hundredth of a second or so at a time, with the speaker and the microphone evened out.
struct SoundShape: Sendable {
    static let hop = 80, sizes = 13
    static let step = Double(hop) / Media.rate
    private static let window = 400, length = 512, bands = 24
    var values: [Float] = []
    var loud: [Float] = []
    var count: Int { loud.count }

    init(_ pcm: [Float]) {
        let size = Self.sizes, half = Self.length / 2
        guard pcm.count > Self.window, let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self) else { return }
        let hann = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.window, isHalfWindow: false)
        func pitch(_ hertz: Double) -> Double { 1127 * log(1 + hertz / 700) }
        let low = pitch(100), high = pitch(7600)
        let edges = (0...Self.bands + 1).map { 700 * (exp((low + (high - low) * Double($0) / Double(Self.bands + 1)) / 1127) - 1) * Double(Self.length) / Media.rate }
        let filters = (1...Self.bands).map { band in
            (Int(edges[band - 1])...Int(edges[band + 1]) + 1).compactMap { bin -> (Int, Float)? in
                let at = Double(bin)
                let weight = at < edges[band] ? (at - edges[band - 1]) / (edges[band] - edges[band - 1]) : (edges[band + 1] - at) / (edges[band + 1] - edges[band])
                return weight > 0 && bin < half ? (bin, Float(weight)) : nil
            }
        }
        let waves = (0..<size).map { row in (0..<Self.bands).map { cos(Float.pi * Float(row) * (Float($0) + 0.5) / Float(Self.bands)) } }
        let frames = pcm.count / Self.hop
        values.reserveCapacity(frames * size)
        loud.reserveCapacity(frames)
        var real = [Float](repeating: 0, count: half), other = real, power = real
        var piece = [Float](repeating: 0, count: Self.length), levels = [Float](repeating: 0, count: Self.bands)
        for frame in 0..<frames {
            let from = frame * Self.hop - Self.window / 2
            for index in 0..<Self.window {
                let at = from + index
                piece[index] = at > 0 && at < pcm.count ? (pcm[at] - 0.97 * pcm[at - 1]) * hann[index] : 0
            }
            real.withUnsafeMutableBufferPointer { real in
                other.withUnsafeMutableBufferPointer { other in
                    var split = DSPSplitComplex(realp: real.baseAddress!, imagp: other.baseAddress!)
                    piece.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half)) }
                    fft.forward(input: split, output: &split)
                    vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
                }
            }
            for band in filters.indices { levels[band] = log(filters[band].reduce(Float(0)) { $0 + power[$1.0] * $1.1 } + 1e-6) }
            loud.append(levels.reduce(0, +) / Float(Self.bands))
            for row in 0..<size { values.append(vDSP.dot(levels, waves[row]) * (row == 0 ? 0.5 : 1)) }
        }
        let cut = loud.sorted()[frames * 3 / 10]
        let speech = loud.indices.filter { loud[$0] > cut }
        guard !speech.isEmpty else { return }
        for row in 0..<size {
            let middle = speech.reduce(Float(0)) { $0 + values[$1 * size + row] } / Float(speech.count)
            let spread = (speech.reduce(Float(0)) { $0 + pow(values[$1 * size + row] - middle, 2) } / Float(speech.count)).squareRoot() + 1e-3
            for frame in 0..<frames { values[frame * size + row] = max(-4, min(4, (values[frame * size + row] - middle) / spread)) }
        }
    }
}

extension SpokenCopy {
    struct Shapes { var copy: SoundShape; var take: SoundShape; var starts: [Double?]; var quiet: [Bool] }

    func shapes(_ take: [Float]) -> Shapes {
        let copy = SoundShape(pcm)
        // Where the copy rests between phrases. The recording may not rest there.
        let sorted = copy.loud.sorted()
        let line = sorted.isEmpty ? 0 : sorted[sorted.count / 50] + (sorted[sorted.count * 9 / 10] - sorted[sorted.count / 50]) * 0.2
        var quiet = copy.loud.map { $0 < line }
        var from = 0
        while from < quiet.count {
            var to = from
            while to < quiet.count, quiet[to] { to += 1 }
            if to - from < 20 { for index in from..<to { quiet[index] = false } } // under 0.1s it is part of a word
            from = max(to, from + 1)
        }
        return Shapes(copy: copy, take: SoundShape(take), starts: starts, quiet: quiet)
    }
}

extension SpokenCopy.Shapes {
    /// Word starts inside one unbroken stretch of speech. `near` holds where the recogniser put them, and no word moves far from there.
    func starts(of words: Range<Int>, in sound: Span, near: [Double], reach: Double = 0.25) -> [Double]? {
        let step = SoundShape.step, size = SoundShape.sizes
        guard words.count > 1, let first = starts[words.lowerBound] else { return nil }
        let last = starts[words.upperBound...].compactMap { $0 }.first ?? Double(copy.count) * step
        let rows = (Int(first / step)..<max(Int(first / step), min(copy.count, Int(last / step)))).filter { !quiet[$0] }
        let low = max(0, Int(sound.start / step)), high = min(take.count, Int(sound.end / step))
        let count = rows.count, wide = high - low
        guard count > 8, wide > 8 else { return nil }

        // Which row each word starts on, and which rows should land near where.
        var marks: [(word: Int, row: Int)] = [(0, 0)]
        for word in words.dropFirst() {
            guard let start = starts[word], let row = rows.firstIndex(where: { $0 >= Int(start / step) }), row > marks[marks.count - 1].row else { continue }
            marks.append((word - words.lowerBound, row))
        }
        guard marks.count > 1 else { return nil }
        var pins = marks.map { (row: Double($0.row), at: $0.word == 0 ? 0 : min(Double(wide), max(0, near[$0.word] / step - Double(low)))) }
        pins.append((Double(count), Double(wide)))
        let band = Int(reach / step), span = 2 * band + 1
        var left = [Int](repeating: 0, count: count), pin = 0
        for row in 0..<count {
            while pin + 2 < pins.count, Double(row) >= pins[pin + 1].row { pin += 1 }
            let a = pins[pin], b = pins[pin + 1]
            left[row] = Int(a.at + (b.at - a.at) * (Double(row) - a.row) / max(1, b.row - a.row)) - band
        }
        let still: Float = 1.5 // holding one side in place while the other moves on
        var cost = [Float](repeating: .infinity, count: count * span), back = [UInt8](repeating: 0, count: count * span)
        for row in 0..<count {
            let from = rows[row] * size
            for slot in 0..<span {
                let at = left[row] + slot
                guard at >= 0, at < wide else { continue }
                var away: Float = 0
                for index in 0..<size { let gap = copy.values[from + index] - take.values[(low + at) * size + index]; away += gap * gap }
                away = away.squareRoot()
                let here = row * span + slot
                var best = Float.infinity, way: UInt8 = 0
                if row == 0 { if at == 0 { best = 0 } }
                else {
                    let above = at - left[row - 1]
                    if above >= 1, above <= span, cost[(row - 1) * span + above - 1] < best { best = cost[(row - 1) * span + above - 1]; way = 1 }
                    if above >= 0, above < span, cost[(row - 1) * span + above] + still < best { best = cost[(row - 1) * span + above] + still; way = 2 }
                }
                if slot > 0, cost[here - 1] + still < best { best = cost[here - 1] + still; way = 3 }
                cost[here] = best + away
                back[here] = way
            }
        }
        var row = count - 1, at = wide - 1
        guard at - left[row] >= 0, at - left[row] < span, cost[row * span + at - left[row]].isFinite else { return nil }
        var land = [Int](repeating: 0, count: count)
        while true {
            land[row] = at
            switch back[row * span + at - left[row]] {
            case 1: row -= 1; at -= 1
            case 2: row -= 1
            case 3: at -= 1
            default:
                var out = near
                for mark in marks.dropFirst() { out[mark.word] = Double(low + land[mark.row]) * step }
                return out
            }
        }
    }
}
