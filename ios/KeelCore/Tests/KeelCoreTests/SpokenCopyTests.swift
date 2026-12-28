import AVFoundation
import Foundation
import Testing
@testable import KeelCore

@Test func wordStartsComeFromTheSpokenCopy() async throws {
    let text = "We walked down to the water with a cup of coffee".split(separator: " ").map(String.init)
    // Read by the same voice, so where each word starts is known. The recogniser's times are off by up to a tenth of a second.
    guard AVSpeechSynthesisVoice(language: "en-US") != nil else { return } // no voice on this machine
    // The voice loses its word marks while every core is busy, as they are when all tests run at once. So this waits up to 30 seconds for a quieter moment.
    let began = ContinuousClock.now
    var made = await SpokenCopy.make(text, language: "en-US")
    while made?.starts.contains(nil) ?? true, began.duration(to: .now) < .seconds(30) {
        try await Task.sleep(for: .seconds(0.5))
        made = await SpokenCopy.make(text, language: "en-US")
    }
    let copy = try #require(made)
    let truth = copy.starts.compactMap { $0 }
    try #require(truth.count == text.count)
    let end = Double(copy.pcm.count) / 16000
    let raw = text.indices.map { index in
        let off = index % 2 == 0 ? 0.1 : -0.1
        return RawWord(text[index], max(0, truth[index] + off - WordTimes.early), (index + 1 < truth.count ? truth[index + 1] : end) + off - WordTimes.early)
    }
    func worst(_ take: Take) -> Double { zip(take.words.filter { $0.kind == .word }.dropFirst(), truth.dropFirst()).map { abs($0.start - $1) }.max() ?? 1 }
    let plain = WordTimes.take(raw: raw, pcm: copy.pcm, rate: 16000), guided = WordTimes.take(raw: raw, pcm: copy.pcm, rate: 16000, copy: copy)
    #expect(guided.words.filter { $0.kind == .word }.map(\.text) == text)
    #expect(worst(plain) > 0.08)
    #expect(worst(guided) < 0.03)
}

@Test func aBadCopyLeavesTheTimesAlone() async {
    let raw = [RawWord("one", 0.1, 0.4), RawWord("two", 0.5, 0.9)], hum = (0..<16000).map { Float(sin(Double($0) * 0.2)) * 0.3 }
    let plain = WordTimes.take(raw: raw, pcm: hum, rate: 16000).words
    #expect(WordTimes.take(raw: raw, pcm: hum, rate: 16000, copy: SpokenCopy(pcm: [], starts: [nil, nil])).words == plain)
    #expect(WordTimes.take(raw: raw, pcm: hum, rate: 16000, copy: SpokenCopy(pcm: hum, starts: [0])).words == plain)
    #expect(await SpokenCopy.make([], language: "en-US") == nil)
}
