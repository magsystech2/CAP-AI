import AVFoundation
import Foundation
import Testing
@testable import KeelCore

// MARK: A part that couldn't be read

/// A sound file with a tone in every second, so every part of it has something to hear.
private func recording(_ seconds: Double, in folder: URL) throws -> AVURLAsset {
    let url = folder.appending(path: "talk.wav"), format = AVAudioFormat(standardFormatWithSampleRate: Media.rate, channels: 1)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings), frames = AVAudioFrameCount(seconds * Media.rate)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for index in 0..<Int(frames) {
        let time = Double(index) / Media.rate, second = time - time.rounded(.down)
        buffer.floatChannelData![0][index] = second > 0.2 && second < 0.7 ? Float(sin(time * 2 * .pi * 220)) * 0.4 : 0
    }
    try file.write(from: buffer)
    return AVURLAsset(url: url)
}

/// Counts what it is given, and fails on the parts it is told to.
private actor Ears {
    private var calls = 0
    let broken: Set<Int>
    init(broken: Set<Int>) { self.broken = broken }
    var count: Int { calls }
    func hear(_ samples: [Float]) throws -> Heard? {
        calls += 1
        if broken.contains(calls) { throw MediaError.unreadable }
        return Heard(words: stride(from: 0.2, to: Double(samples.count) / Media.rate - 0.5, by: 1).map { RawWord("word", $0, $0 + 0.5) }, hearsFillers: true)
    }
}

@Test func aPartThatCannotBeReadIsNamed() async throws {
    let folder = try workspace(); defer { try? FileManager.default.removeItem(at: folder) }
    let asset = try recording(12, in: folder)
    func read(_ broken: Set<Int>) async throws -> (Reading, Int) {
        let ears = Ears(broken: broken)
        let reading = try await Media.read(asset, duration: 12, language: "en-US", part: 4) { try await ears.hear($0) }
        return (reading, await ears.count)
    }
    let (good, calls) = try await read([])
    #expect(good.recognized && good.take.unread == nil && good.take.words.count { $0.kind == .word } >= 10)
    // One hiccup is forgotten: the part is heard again.
    let (again, more) = try await read([2])
    #expect(again.take == good.take && more == calls + 1)
    // The second part fails twice. Its place is kept, and the parts around it have their words.
    let (partly, _) = try await read([2, 3])
    let gap = try #require(partly.take.unread?.first)
    #expect(partly.recognized && partly.take.unread?.count == 1 && gap.start > 2 && gap.end < 9 && partly.take.duration == 12)
    #expect(!partly.take.words.contains { $0.kind == .word && $0.start >= gap.start && $0.end <= gap.end })
    #expect(partly.take.words.contains { $0.kind == .word && $0.end <= gap.start } && partly.take.words.contains { $0.kind == .word && $0.start >= gap.end })
    // Without a single word there is no gap to fill. The whole video can be read again.
    let (none, _) = try await read(Set(1...40))
    #expect(!none.recognized && none.take.unread == nil)

    // Only that stretch is read again, on the video's own clock.
    let ears = Ears(broken: [])
    let missing = try await Media.read(asset, from: gap.start, duration: gap.length, language: "en-US", part: 300) { try await ears.hear($0) }
    #expect(missing.recognized && near(missing.take.duration, gap.length))
}

/// "one two" | (5 seconds that couldn't be read) | "three um four" | "five", with an edit of every kind around the gap.
private func gapped() -> Project {
    var words: [Word] = []
    func add(_ text: String, _ start: Double, _ end: Double, _ kind: Kind = .word, _ auto: Reason? = nil) { words.append(Word(id: words.count, text: text, start: start, end: end, auto: auto, kind: kind)) }
    add("one", 0, 0.5); add("two", 0.5, 1); add("", 1, 2.2, .pause, .pause)           // 0 1 2, the pause crosses into the gap at 2
    add("", 2.2, 4, .sound); add("", 4, 5, .pause, .pause); add("", 5, 7, .sound)     // 3 4 5
    add("three", 7, 7.5); add("um", 7.5, 8, .word, .filler); add("four", 8, 8.5)      // 6 7 8
    add("", 8.5, 9.5, .pause, .pause); add("five", 9.5, 10)                           // 9 10
    var take = Take(words: words, duration: 10)
    take.unread = [Span(2, 7)]
    var it = project(take)
    it.review = SeenCuts(seen: [2, 4, 7, 9])
    it.edits.keep = [1: false, 7: true]
    it.edits.locked = [8]
    it.edits.fixed = [10: "FIVE"]
    return it
}
/// What was in the gap: "hello um there" with a pause at 4 to 5.
private func filling() -> Take {
    func word(_ text: String, _ start: Double, _ end: Double, _ kind: Kind = .word, _ auto: Reason? = nil) -> Word { Word(id: 0, text: text, start: start, end: end, auto: auto, kind: kind) }
    var take = Take(words: [], duration: 0)
    take.append(Take(words: [word("", 0, 0.3, .pause, .pause), word("hello", 0.3, 1), word("um", 1, 2, .word, .filler), word("", 2, 3, .pause, .pause), word("there", 3, 5)], duration: 5))
    return take
}

@Test func readingAGapKeepsEverythingAroundIt() throws {
    var it = gapped()
    let old = it, length = it.take.duration
    #expect(!it.fill(Span(2, 6), with: filling()) && it == old) // not a gap it knows
    let filled = it.fill(Span(2, 7), with: filling())
    #expect(filled && it.take.unread == nil && it.take.duration == length)
    #expect(it.take.words.filter { $0.kind == .word }.map(\.text) == ["one", "two", "hello", "um", "there", "three", "um", "four", "five"])
    // The words are in order, without holes, and numbered from nothing.
    #expect(it.take.words.map(\.id) == Array(it.take.words.indices))
    #expect(zip(it.take.words, it.take.words.dropFirst()).allSatisfy { near($0.end, $1.start) } && it.take.words.last?.end == 10)
    func id(_ text: String, last: Bool = false) throws -> Int { try #require(last ? it.take.words.last { $0.text == text }?.id : it.take.words.first { $0.text == text }?.id) }
    // Every edit is still on its own word.
    #expect(try it.edits.keep == [id("two"): false, id("um", last: true): true] && it.edits.locked == [id("four")] && it.edits.fixed == [id("five"): "FIVE"])
    #expect(it.captions(it.plan).flatMap(\.parts).map(\.text) == ["one", "hello", "there", "three", "um", "four", "FIVE"])
    // Only the new "um" waits to be looked at. The pauses had been.
    #expect(try it.unreviewed == [id("um")])
}

@Test func readingAGapKeepsTheScenes() throws {
    var it = gapped()
    it.edits.scenes = [Scene(6, 10), Scene(0, 5)] // the end was moved to the front
    it.fill(Span(2, 7), with: filling())
    let scenes = it.scenes.map { it.take.words(in: $0).filter { $0.kind == .word }.map(\.text).joined(separator: " ") }
    #expect(scenes.first == "three um four five" && scenes.dropFirst().joined(separator: " ") == "one two hello um there")
    #expect(Set(it.scenes.flatMap { it.take.words(in: $0).map(\.id) }) == Set(it.take.words.map(\.id)))
}

@Test func aGapInALaterClipStaysInItsClip() throws {
    var it = project(say("hello there"))
    let start = it.clips[0].end
    var second = gapped().take
    second.unread = [Span(0, 2)]
    it.add(Clip(file: "b.mov", info: SourceInfo(duration: 10, width: 1080, height: 1920, fps: 1000)), second, heard: true)
    #expect(it.take.unread?.count == 1)
    let gap = try #require(it.take.unread?.first)
    #expect(near(gap.start, start) && near(gap.length, 2))
    var read = Take(words: [Word(id: 0, text: "hi", start: 0, end: 2)], duration: 2)
    read.unread = [Span(1, 2)] // even a second try can miss some of it
    it.fill(gap, with: read)
    #expect(it.take.words.filter { $0.kind == .word }.map(\.text) == ["hello", "there", "hi", "three", "um", "four", "five"])
    #expect(it.take.words.first { $0.text == "hi" }.map { near($0.start, start) } == true && it.take.unread.map { near($0[0].start, start + 1) } == true)
    let again = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(it))
    #expect(again.take == it.take)
}

@Test func theQualityCheckNamesWhatIsMissing() {
    var it = gapped()
    it.brief = "one two three\nshipping is free"
    let notes = CutReview(it, folder: .temporaryDirectory).warnings
    #expect(notes.contains { $0.contains("0:02 to 0:07") } && notes.contains { $0.contains("2 must-say lines are not in your cut") })
}

@Test func spareRoomIsGivenUpOnce() throws {
    let folder = try workspace(); defer { try? FileManager.default.removeItem(at: folder) }
    let reserve = StorageReserve(folder.appending(path: "reserve"), size: 4096)
    let empty = reserve.release()
    reserve.hold(); reserve.hold()
    let size = try folder.appending(path: "reserve").resourceValues(forKeys: [.fileSizeKey]).fileSize
    let first = reserve.release(), second = reserve.release()
    #expect(!empty && size == 4096 && first && !second)
}

@Test func aFullDeviceIsToldApartFromABadVideo() {
    let full = CocoaError(.fileWriteOutOfSpace), posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
    let film = NSError(domain: AVFoundationErrorDomain, code: AVError.diskFull.rawValue)
    let wrapped = NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue, userInfo: [NSUnderlyingErrorKey: posix])
    let bad = NSError(domain: AVFoundationErrorDomain, code: AVError.fileFormatNotRecognized.rawValue)
    let others: [Error] = [bad, CocoaError(.fileReadNoSuchFile), MediaError.unreadable, CancellationError()]
    let told = ([full, posix, film, wrapped] + others).map(\.isOutOfSpace)
    #expect(told == [true, true, true, true, false, false, false, false])
}
