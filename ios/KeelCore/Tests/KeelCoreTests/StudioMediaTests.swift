@preconcurrency import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import KeelCore

/// Writes a short one-color video, with no sound track at all. The right half can have those colors the other way around.
func film(_ url: URL, red: UInt8, green: UInt8, blue: UInt8, seconds: Double, halves: Bool = false) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<Int(seconds * 30) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<240 { for x in 0..<320 { let at = y * row + x * 4, turned = halves && x >= 160; (bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]) = (turned ? red : blue, green, turned ? blue : red, 255) } }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
    #expect(writer.status == .completed)
}

/// The middle of the frame shown at a moment, as red, green and blue.
func color(_ asset: AVAsset, at time: Double) async throws -> [Int] {
    let maker = AVAssetImageGenerator(asset: asset)
    (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
    let image = CIImage(cgImage: try await maker.image(at: CMTime(seconds: time, preferredTimescale: 600)).image)
    var pixel = [UInt8](repeating: 0, count: 4)
    CIContext().render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: image.extent.midX, y: image.extent.midY, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    return pixel.prefix(3).map(Int.init)
}

func workspace() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "studio-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

func silentProject(_ folder: URL) async throws -> Project {
    try await film(folder.appending(path: "main.mp4"), red: 40, green: 160, blue: 60, seconds: 4)
    let info = try await Media.info(AVURLAsset(url: folder.appending(path: "main.mp4")))
    var it = Project(title: "t", clip: Clip(file: "main.mp4", info: info), take: .silent(info.duration), hasTranscript: false, hearsFillers: false)
    it.look.style = .off
    return it
}

@Test func aSilentVideoReadsAndExports() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    let it = try await silentProject(folder), asset = AVURLAsset(url: folder.appending(path: "main.mp4"))
    let reading = try await Media.read(asset, duration: it.clips[0].info.duration)
    #expect(reading.take == .silent(it.clips[0].info.duration) && !reading.recognized)
    let cut = try await CutVideo.build(it, plan: it.plan, folder: folder, painter: CaptionPainter(), finish: it.finish, shortSide: 240)
    let out = folder.appending(path: "out.mp4")
    try await cut.export(to: out) { _ in }
    #expect(abs(try await AVURLAsset(url: out).load(.duration).seconds - 4) < 0.1)
}

@Test func bRollStopsOnTimeAndKeepsItsColor() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var it = try await silentProject(folder)
    try await film(folder.appending(path: "broll-1.mp4"), red: 190, green: 50, blue: 50, seconds: 3)
    var alone = it
    alone.clips[0].file = "broll-1.mp4"
    alone.clips[0].info.duration = 3
    alone.take = .silent(3)
    it.cutaway = Cutaway(file: "broll-1.mp4", start: 1, length: 1)
    var shown: [[Int]] = []
    for (project, name) in [(it, "a.mp4"), (alone, "b.mp4")] {
        let cut = try await CutVideo.build(project, plan: project.plan, folder: folder, painter: CaptionPainter(), finish: project.finish, shortSide: 240)
        try await cut.export(to: folder.appending(path: name)) { _ in }
    }
    for time in [0.5, 1.5, 2.2, 3.5] { shown.append(try await color(AVURLAsset(url: folder.appending(path: "a.mp4")), at: time)) }
    let red = try await color(AVURLAsset(url: folder.appending(path: "b.mp4")), at: 1)
    func same(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 8 } }
    #expect(same(shown[1], red), "B-roll \(shown[1]) should look like the clip itself \(red)")
    #expect(same(shown[2], shown[0]) && same(shown[3], shown[0]), "The main picture is back after the B-roll: \(shown)")
}

@Test func aBackgroundChangeSparesShotsWithoutAPerson() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var it = try await silentProject(folder)
    it.finish.replaceBackground = true
    let cut = try await CutVideo.build(it, plan: it.plan, folder: folder, painter: CaptionPainter(), finish: it.finish, shortSide: 240)
    try await cut.export(to: folder.appending(path: "out.mp4")) { _ in }
    #expect(try await color(AVURLAsset(url: folder.appending(path: "out.mp4")), at: 1)[1] > 100)
}

@Test func partsOfALongTakeJoinWithoutAGap() {
    func pause(_ a: Double, _ b: Double) -> Word { Word(id: 0, text: "", start: a, end: b, auto: .pause, kind: .pause) }
    func word(_ a: Double, _ b: Double) -> Word { Word(id: 0, text: "hi", start: a, end: b) }
    func joined(_ a: [Word], _ b: [Word]) -> Take { var it = Take(words: a, duration: 10); it.join(Take(words: b, duration: 10)); return it }
    let across = joined([word(0, 9), pause(9, 10)], [pause(0, 1), word(1, 10)])
    #expect(across.words.map(\.kind) == [.word, .pause, .word] && across.words[1].length == 2)
    for take in [across, joined([word(0, 9.9)], [word(0.1, 10)]), joined([word(0, 9.8)], [word(0.2, 10)]), joined([word(0, 9.5), pause(9.5, 10)], [word(0.1, 10)])] {
        #expect(take.words.map(\.id) == Array(take.words.indices) && take.duration == 20)
        for (a, b) in zip(take.words, take.words.dropFirst()) { #expect(abs(a.end - b.start) < 1e-9) }
    }
}

@Test func aLongTakePartsAtTheQuietestMoment() {
    var samples = [Float](repeating: 0.3, count: 40 * 16000)
    for index in Int(30.0 * 16000)..<Int(30.5 * 16000) { samples[index] = 0.001 }
    let at = Double(Media.quietest(samples)) / 16000
    #expect(at > 30 && at < 30.5)
}

@Test func theAssistantOnlyOffersWhatWasAsked() {
    let all = StudioAction.allCases
    #expect(StudioAction.settle(all, for: "translate this to French").isEmpty)
    #expect(StudioAction.settle(all, for: "delete the second sentence").isEmpty)
    #expect(StudioAction.settle([.square, .review], for: "a square product review") == [.review, .square])
    #expect(StudioAction.settle([.blur, .black], for: "blur the background") == [.blur])
    #expect(StudioAction.settle([.reel, .tutorial], for: "a wide reel") == [.reel])
}

@Test func subtitlesJoinWordsTheWayEachLanguageDoes() {
    func line(_ words: [String]) -> String { Caption(parts: words.map { .init(id: 0, text: $0, start: 0, end: 1) }, end: 1).text }
    #expect(line(["hello", "there"]) == "hello there")
    #expect(line(["今日", "は", "LineCut", "です"]) == "今日は LineCut です")
}

@Test func onlyUnusedBRollIsRemoved() throws {
    var it = project("one two")
    it.cutaway = Cutaway(file: "broll-kept.mov", start: 0, length: 1)
    let folder = FileManager.default.temporaryDirectory.appending(path: it.id.uuidString), store = ProjectStore(folder: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["broll-kept.mov", "broll-old.mov", "clip-1.mov"] { try Data([1]).write(to: folder.appending(path: name)) }
    store.removeUnusedLayers()
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: "broll-old.mov").path), "Nothing goes when no revision can be read")
    try store.save(it)
    store.removeUnusedLayers()
    let left = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    #expect(left.isSuperset(of: ["broll-kept.mov", "clip-1.mov"]) && !left.contains("broll-old.mov"))
}

@Test func aSilentClipBesideATalkingOneKeepsTheTranscript() {
    var it = project(.silent(4))
    (it.hasTranscript, it.hearsFillers) = (false, false)
    let talk = project("hello there")
    it.add(talk.clips[0], talk.take, heard: true)
    #expect(it.hasTranscript && it.hearsFillers)
    it.add(talk.clips[0], .silent(4), heard: nil)
    #expect(it.hasTranscript && it.hearsFillers)
}

@Test func theMaskKeepsThePersonAndHidesTheRest() {
    let frame = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 800))
    let mask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 50, height: 100)).composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 200)))
    let out = keep(mask, of: frame, replace: true)
    func light(_ x: Double, _ y: Double) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(out, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return pixel[0]
    }
    #expect(out.extent == frame.extent)
    #expect(light(100, 200) > 240 && light(300, 200) < 15 && light(100, 600) < 15)
}

@Test func splitExportStartsAtTheSelectedClip() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var it = try await silentProject(folder)
    let second = folder.appending(path: "second.mp4")
    try await film(second, red: 190, green: 50, blue: 50, seconds: 2)
    let info = try await Media.info(AVURLAsset(url: second))
    it.add(Clip(file: "second.mp4", info: info), .silent(info.duration), heard: nil)
    let cut = try await CutVideo.build(it, plan: it.plan, folder: folder, painter: CaptionPainter(), finish: it.finish, shortSide: 240)
    let ranges = OutputParts.chapters([4]).ranges(duration: cut.duration)
    try #require(ranges.count == 2)
    for (i, range) in ranges.enumerated() {
        let url = folder.appending(path: "part-\(i).mp4")
        try await cut.export(to: url, segment: range) { _ in }
        let asset = AVURLAsset(url: url)
        let length = try await asset.load(.duration).seconds
        #expect(abs(length - (range.upperBound - range.lowerBound)) < 0.1)
        let pixel = try await color(asset, at: 0.5)
        if i == 0 { #expect(pixel[1] > pixel[0]) }
        else { #expect(pixel[0] > pixel[1]) }
    }
}

@Test func filmedPartsBecomeOneFilm() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let red = folder.appending(path: "1.mp4"), blue = folder.appending(path: "2.mp4")
    try await film(red, red: 220, green: 20, blue: 20, seconds: 1)
    try await film(blue, red: 20, green: 20, blue: 220, seconds: 2)
    let films = try await Media.join([red, blue], in: folder)
    #expect(films.count == 1)
    let asset = AVURLAsset(url: films[0])
    #expect(abs(try await Media.info(asset).duration - 3) < 0.05)
    let first = try await color(asset, at: 0.9), second = try await color(asset, at: 1.1)
    #expect(first[0] > first[2] && second[2] > second[0])
    #expect(!FileManager.default.fileExists(atPath: red.path))
    #expect(abs(try await Media.info(asset).fps - 30) < 0.1)
    #expect(Media.steady(29.56, shortest: 1.0 / 30) == 30 && Media.steady(29.97, shortest: 1.0 / 30) == 29.97)
    #expect(Media.steady(15, shortest: 1.0 / 30) == 15 && Media.steady(28, shortest: 0) == 28 && Media.steady(0, shortest: 0) == 30)
    // One part is handed back as it is.
    #expect(try await Media.join([films[0]], in: folder) == films)
}

@Test func filmFinishWarmsTheEdgeAndKeepsTheRest() throws {
    let size = CGSize(width: 90, height: 160), gray = CIImage(color: CIColor(red: 0.4, green: 0.4, blue: 0.4)).cropped(to: CGRect(origin: .zero, size: size)), context = CIContext()
    func mean(_ image: CIImage, _ area: CGRect) -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image.cropped(to: area).applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: area)]), toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel.map(Int.init)
    }
    let left = CGRect(x: 0, y: 0, width: 40, height: 160), edge = CGRect(x: 84, y: 0, width: 6, height: 160), base = mean(gray, left)
    let lit = FilmFinish.draw(gray, grain: false, light: true, at: 1, size: size), warm = mean(lit, edge)
    #expect(warm[0] > base[0] + 60 && warm[0] > warm[2] + 40)
    #expect(abs(mean(lit, left)[0] - base[0]) < 4)
    // Grain changes the texture, not how bright the picture is.
    #expect(abs(mean(FilmFinish.draw(gray, grain: true, light: false, at: 1, size: size), left)[0] - base[0]) < 14)
    #expect(FilmFinish.draw(gray, grain: true, light: true, at: 1, size: size).extent == CGRect(origin: .zero, size: size))
    #expect(try JSONDecoder().decode(Finish.self, from: Data("{\"zoom\":\"off\"}".utf8)).grain == nil)
}
