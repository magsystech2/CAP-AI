import AVFoundation

/// Short sound effects, made from maths, so there is nothing to license.
public enum Effect: String, CaseIterable, Identifiable, Sendable {
    case whoosh, swipe, riser, drop, pop, bubble, blip, ding, chime, bell, click, tick, thud, knock, right, wrong
    public var id: Self { self }

    public func samples(rate: Double = 48000) -> [Float] {
        var seed: UInt64 = 7
        func noise() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 30) - 1 }
        func make(_ length: Double, _ wave: (Double, Double) -> Double) -> [Double] {
            (0..<Int(length * rate)).map { let t = Double($0) / rate; return wave(t, t / length) }
        }
        func tone(_ hertz: Double, _ t: Double) -> Double { sin(2 * .pi * hertz * t) }
        /// Noise through a filter that sweeps from one pitch to another.
        func sweep(_ length: Double, _ from: Double, _ to: Double, _ shape: (Double) -> Double) -> [Double] {
            var low = 0.0, band = 0.0
            return make(length) { _, share in
                let f = 2 * sin(.pi * (from * pow(to / from, share)) / rate)
                low += f * band
                band += f * (noise() - low - 0.35 * band)
                return band * shape(share)
            }
        }
        /// A tone that glides, with its phase kept continuous.
        func glide(_ length: Double, _ from: Double, _ to: Double, _ shape: (Double) -> Double) -> [Double] {
            var phase = 0.0
            return make(length) { _, share in phase += 2 * .pi * from * pow(to / from, share) / rate; return sin(phase) * shape(share) }
        }
        func notes(_ length: Double, _ list: [(at: Double, hertz: Double)], fall: Double) -> [Double] {
            make(length) { t, _ in list.reduce(0) { sum, note in
                let since = t - note.at
                return since < 0 ? sum : sum + (tone(note.hertz, since) + 0.35 * tone(note.hertz * 2.76, since) * exp(-since * 9)) * exp(-since * fall) * min(1, since * 400)
            } }
        }
        let hump = { (x: Double) in pow(sin(.pi * x), 2) }
        let raw: [Double] = switch self {
        case .whoosh: sweep(0.6, 300, 2600, hump)
        case .swipe: sweep(0.28, 900, 5000, hump)
        case .riser: zip(sweep(1.4, 250, 5000) { $0 * $0 }, glide(1.4, 180, 900) { 0.5 * $0 * $0 }).map { $0 + $1 }
        case .drop: glide(0.7, 420, 45) { pow(1 - $0, 1.5) }
        case .pop: glide(0.09, 500, 1100) { 1 - $0 }
        case .bubble: glide(0.2, 280, 1300) { hump($0) }
        case .blip: glide(0.12, 1300, 1300) { hump($0) }
        case .ding: notes(1, [(0, 1568)], fall: 5)
        case .chime: notes(1.2, [(0, 1047), (0.12, 1319), (0.24, 1568)], fall: 4.5)
        case .bell: notes(1.4, [(0, 784), (0, 1175)], fall: 3.5)
        case .click: make(0.05) { t, _ in (noise() * 0.6 + tone(2400, t)) * exp(-t * 180) }
        case .tick: make(0.04) { t, _ in tone(4200, t) * exp(-t * 200) }
        case .thud: make(0.4) { t, _ in tone(70 + 60 * exp(-t * 30), t) * exp(-t * 12) + noise() * 0.25 * exp(-t * 90) }
        case .knock: make(0.32) { t, _ in [0, 0.15].reduce(0) { $0 + (t < $1 ? 0 : tone(230, t - $1) * exp(-(t - $1) * 45)) } }
        case .right: notes(0.7, [(0, 880), (0.11, 1319)], fall: 7)
        case .wrong: make(0.5) { t, share in (tone(155, t) > 0 ? 0.6 : -0.6) * (abs(share - 0.45) < 0.05 ? 0 : 1) * min(1, (1 - share) * 8) }
        }
        let peak = raw.map(abs).max() ?? 1, tail = Int(0.01 * rate)
        return raw.enumerated().map { index, value in Float(0.85 * value / peak * min(1, Double(raw.count - 1 - index) / Double(tail))) }
    }

    public func write(to url: URL) throws {
        let sound = samples()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count)) else { throw MediaError.unreadable }
        buffer.frameLength = buffer.frameCapacity
        for (index, value) in sound.enumerated() { buffer.floatChannelData![0][index] = value }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    }
}
