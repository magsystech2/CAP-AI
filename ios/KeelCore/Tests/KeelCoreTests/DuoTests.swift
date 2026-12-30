@preconcurrency import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import KeelCore

@Test func smallPictureStaysInsideWhereverItIsPut() {
    let size = CGSize(width: 1080, height: 1920), whole = CGRect(origin: .zero, size: size)
    for x in [-1.0, 0, 0.5, 1, 3] { for y in [-1.0, 0.5, 2] { for width in [0.0, 0.3, 5] {
        #expect(whole.contains(Inset(x: x, y: y, width: width).rect(in: size)))
    } } }
    let usual = Inset.usual.rect(in: size)
    #expect(usual.midX > 700 && usual.midY > 960) // lower right
    let far = Inset(x: 3, y: 2, width: 5).settled(in: size)
    #expect(far.settled(in: size).rect(in: size).integral == far.rect(in: size).integral)
}

@Test func smallPictureFollowsAFace() {
    let size = CGSize(width: 1080, height: 1920)
    var follower = FaceFollower()
    follower.framing = .close
    let start = follower.crop(size)
    #expect(abs(start.midX - 540) < 1)
    follower.saw(CGRect(x: 0.6, y: 0.6, width: 0.2, height: 0.12))
    let next = follower.crop(size)
    #expect(next.midX - start.midX < 60) // glides, no jump
    for _ in 0..<120 { _ = follower.crop(size) }
    let there = follower.crop(size)
    #expect(there.contains(CGPoint(x: 0.7 * 1080, y: 0.66 * 1920)))
    #expect(there.width < start.width && there.midX > start.midX)
    #expect(CGRect(origin: .zero, size: size).contains(there))
    follower.saw(nil) // a glance away changes nothing
    #expect(abs(follower.crop(size).midX - there.midX) < 20)
    for _ in 0..<10 { follower.saw(nil) }
    for _ in 0..<150 { _ = follower.crop(size) }
    #expect(abs(follower.crop(size).midX - 540) < 25)
}

@Test func framingDecidesHowCloseTheFaceIs() {
    let size = CGSize(width: 1080, height: 1920)
    var follower = FaceFollower(), widths: [Double] = []
    follower.saw(CGRect(x: 0.35, y: 0.5, width: 0.3, height: 0.25)) // a face at arm's length
    for framing in Framing.allCases {
        follower.framing = framing // takes effect without a new face
        for _ in 0..<150 { _ = follower.crop(size) }
        widths.append(follower.crop(size).width)
    }
    #expect(widths[0] == 1080) // wide shows everything the camera sees across
    #expect(widths[0] > widths[1] + 50 && widths[1] > widths[2] + 50)
    #expect(Framing.close.next == .wide)
}

@Test func picturesAreLaidOverEachOther() throws {
    let size = CGSize(width: 270, height: 480), all = CGRect(origin: .zero, size: size)
    let blue = CIImage(color: .blue).cropped(to: all), red = CIImage(color: .red).cropped(to: all)
    let context = CIContext(options: [.workingColorSpace: NSNull()])
    func pixel(_ image: CIImage, _ x: Double, _ y: Double) -> [UInt8] { // y runs down
        var out = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &out, rowBytes: 4, bounds: CGRect(x: x, y: size.height - y - 1, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return out
    }
    let place = Inset.usual.rect(in: size)
    let both = Duo.compose(blue, red, crop: CGRect(x: 30, y: 100, width: 156, height: 200), at: .usual, size: size)
    #expect(both.extent == all)
    #expect(pixel(both, place.midX, place.midY) == [255, 0, 0, 255])
    #expect(pixel(both, 40, 40) == [0, 0, 255, 255])
    #expect(pixel(both, place.minX + 1, place.minY + 1)[2] > 200) // the corner is round, so the large picture shows
    #expect(pixel(Duo.compose(blue, nil, crop: .zero, at: .usual, size: size), place.midX, place.midY) == [0, 0, 255, 255])
}

/// One white flash and one beep at the same moment have to stay together, also when sound comes in ahead of the picture.
private let origin = 5000.0, rate = 48000.0

/// 1024 samples each, with a beep from 1.0 to 1.2 s, or wherever a test wants one.
private func sound(_ index: Int, beep: (Double) -> Bool = { $0 >= 1 && $0 < 1.2 }) throws -> CMSampleBuffer {
    let at = Double(index * 1024) / rate
    var data = (0..<1024).map { n -> Int16 in let t = at + Double(n) / rate; return beep(t) ? Int16(20000 * sin(2 * .pi * 1000 * t)) : 0 }
    var stream = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                             mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 2048, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: 2048, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
    CMBlockBufferReplaceDataBytes(with: &data, blockBuffer: block!, offsetIntoDestination: 0, dataLength: 2048)
    var sample: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: 1024,
                                                         presentationTimeStamp: CMTime(seconds: origin + at, preferredTimescale: 48000), packetDescriptions: nil, sampleBufferOut: &sample)
    return sample!
}

private func frame(_ white: Bool) -> CVPixelBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, 270, 480, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &made)
    CVPixelBufferLockBaseAddress(made!, [])
    memset(CVPixelBufferGetBaseAddress(made!)!, white ? 255 : 0, CVPixelBufferGetDataSize(made!))
    CVPixelBufferUnlockBaseAddress(made!, [])
    return made!
}

@Test func writtenFilmKeepsSoundAndPictureTogether() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    // Filming starts at 0.5 s. Sound from before is already here, and stays 0.2 s ahead of the picture.
    let writer = try FilmWriter(url: url, size: CGSize(width: 270, height: 480), early: try (15..<33).map { try sound($0) })
    var heard = 33
    for n in 15..<75 {
        let time = Double(n) / 30
        while !writer.isReady { try await Task.sleep(for: .milliseconds(5)) }
        writer.add(frame(time >= 0.999 && time < 1.2), at: CMTime(seconds: origin + time, preferredTimescale: 600))
        while Double(heard * 1024) / rate < time + 0.2 { writer.add(try sound(heard)); heard += 1 }
    }
    let film = await withCheckedContinuation { next in writer.finish { next.resume(returning: $0) } }
    let asset = AVURLAsset(url: try #require(film))
    let info = try await Media.info(asset)
    #expect(abs(info.duration - 2) < 0.05 && abs(info.fps - 30) < 0.5 && info.width == 270 && info.height == 480)
    let pcm = try await Media.pcm(asset, duration: info.duration)
    let beep = Double(try #require(pcm.firstIndex { abs($0) > 0.2 })) / Media.rate
    #expect(abs(beep - 0.5) < 0.02)
    let before = try await color(asset, at: 0.45), after = try await color(asset, at: 0.55)
    #expect(before[0] < 60 && after[0] > 200)
}

@Test func filmWithoutPicturesIsNoFilm() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
    let writer = try FilmWriter(url: url, size: CGSize(width: 270, height: 480))
    let film = await withCheckedContinuation { next in writer.finish { next.resume(returning: $0) } }
    #expect(film == nil && !FileManager.default.fileExists(atPath: url.path))
}

@Test func aFilmCutShortIsFoundAgain() async throws {
    let folder = try workspace(), files = FileManager.default
    defer { try? files.removeItem(at: folder) }
    let filming = Leftovers.newFilm(in: folder), left = Leftovers.newFilm(in: folder), torn = Leftovers.newFilm(in: folder)
    let broken = Leftovers.newFilm(in: folder), empty = Leftovers.newFilm(in: folder)
    let writer = try FilmWriter(url: filming, size: CGSize(width: 270, height: 480))
    var heard = 0
    for n in 0..<330 {
        while !writer.isReady { try await Task.sleep(for: .milliseconds(5)) }
        writer.add(frame(false), at: CMTime(seconds: origin + Double(n) / 30, preferredTimescale: 600))
        while Double(heard * 1024) / rate < Double(n) / 30 + 0.2 { writer.add(try sound(heard)); heard += 1 }
    }
    // LineCut closes in the middle of filming. What is on disk by then is all there is.
    try await Task.sleep(for: .milliseconds(300))
    try files.copyItem(at: filming, to: left)
    // The phone went off while the last piece was being written. The film ends before that piece.
    let picture = try #require(try await AVURLAsset(url: left).loadTracks(withMediaType: .video).first)
    let missing = try #require(picture.makeSampleCursor(presentationTimeStamp: CMTime(seconds: 9, preferredTimescale: 600))).currentSampleStorageRange.offset
    try Data(contentsOf: left).prefix(Int(missing)).write(to: torn)
    let yesterday = Date(timeIntervalSinceNow: -86_400)
    for film in [left, torn] { try files.setAttributes([.creationDate: yesterday], ofItemAtPath: film.path) }
    _ = await withCheckedContinuation { next in writer.finish { next.resume(returning: $0) } }
    try files.removeItem(at: filming)
    try Data("not a film".utf8).write(to: broken)
    try Data().write(to: empty)

    let shelf = RecordingShelf(root: folder.appending(path: "Recordings"))
    #expect(await Leftovers(in: folder).rescueFilms(to: shelf))
    let found = shelf.waiting()
    #expect(found.count == 2)
    var lengths: [Double] = []
    for take in found {
        #expect(take.files.count == 1 && abs(take.created.timeIntervalSince(yesterday)) < 2)
        // A project can be made of it: the sound and the picture can be read to the end.
        let film = AVURLAsset(url: try #require(take.urls.first)), info = try await Media.info(film)
        #expect(try await Media.pcm(film, duration: info.duration).count > Int(4 * Media.rate))
        #expect(try await color(film, at: info.duration - 0.2)[0] < 60)
        lengths.append(info.duration)
    }
    #expect(lengths.max()! > 9.9 && lengths.min()! > 4.9, "\(lengths)")
    #expect(try files.contentsOfDirectory(atPath: folder.path) == ["Recordings"])
    // The next launch finds nothing new.
    #expect(await !Leftovers(in: folder).rescueFilms(to: shelf))
    #expect(shelf.waiting().count == 2)
}

/// Every half second the film turns white and beeps for 0.2 s.
private func beep(_ at: Double) -> Bool { at.truncatingRemainder(dividingBy: 0.5) < 0.2 }
private func beeps(in folder: URL) async throws -> Project {
    let film = folder.appending(path: "beeps.mov"), writer = try FilmWriter(url: film, size: CGSize(width: 270, height: 480))
    var heard = 0
    for n in 0..<240 {
        while !writer.isReady { try await Task.sleep(for: .milliseconds(5)) }
        let time = Double(n) / 30
        writer.add(frame(beep(time + 0.001)), at: CMTime(seconds: origin + time, preferredTimescale: 600))
        while Double(heard * 1024) / rate < time + 0.2 { writer.add(try sound(heard, beep: beep)); heard += 1 }
    }
    _ = await withCheckedContinuation { next in writer.finish { next.resume(returning: $0) } }

    let info = try await Media.info(AVURLAsset(url: film))
    var it = Project(title: "t", clip: Clip(file: "beeps.mov", info: info), take: .silent(info.duration), hasTranscript: false, hearsFillers: false)
    it.look.style = .off
    return it
}

/// After cuts, a new order and another speed, sound and picture must still happen together.
@Test(arguments: [1, 1.25, 0.8]) func cutsKeepSoundAndPictureTogether(speed: Double) async throws {
    let folder = try workspace(), out = folder.appending(path: "out.mp4")
    defer { try? FileManager.default.removeItem(at: folder) }
    var it = try await beeps(in: folder)
    it.finish.speed = speed
    // Eleven cuts at crooked places, some of them back in time.
    let spans = [(0.31, 1.17), (1.93, 2.61), (0.77, 1.83), (3.07, 3.41), (5.13, 6.02), (4.29, 5.01), (6.37, 7.33), (2.71, 3.02), (6.11, 6.29), (0.05, 0.63), (7.41, 7.77)]
    let plan = CutPlan(pieces: spans.map { Piece(clip: 0, span: Span($0.0, $0.1)) }, speed: speed)
    let cut = try await CutVideo.build(it, plan: plan, folder: folder, painter: CaptionPainter(), finish: it.finish, shortSide: 240)
    try await cut.export(to: out) { _ in }

    let asset = AVURLAsset(url: out), pcm = try await Media.pcm(asset, duration: plan.length)
    func loud(_ at: Double) -> Float { pcm.dropFirst(Int((at - 0.01) * Media.rate)).prefix(Int(0.02 * Media.rate)).map(abs).max() ?? 0 }
    var wrong: [String] = [], looked = 0
    let maker = AVAssetImageGenerator(asset: asset)
    (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
    maker.maximumSize = CGSize(width: 32, height: 32)
    for step in 1..<Int(plan.length * 20) - 1 {
        let at = Double(step) / 20
        // Right at an edge, one frame or a few samples decide. Only moments well inside a beep or a silence can be wrong.
        let near = stride(from: -0.05, through: 0.05, by: 0.004).map { beep(plan.source(at: at + $0)) }
        guard Set(near).count == 1 else { continue }
        let sound = loud(at)
        looked += 1
        let image = CIImage(cgImage: try await maker.image(at: CMTime(seconds: at, preferredTimescale: 600)).image)
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: image.extent.midX, y: image.extent.midY, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        if (pixel[0] > 128) != near[0] || (sound > 0.05) != near[0] { wrong.append("\(at): beep \(near[0]), picture \(pixel[0]), sound \(sound)") }
    }
    #expect(looked > 40)
    #expect(wrong.isEmpty, "\(wrong)")
}

/// Frames rarely fall on whole steps of the clock, so lengths get rounded. One hair too many at the end once made a third of all cuts impossible to save.
@Test func everyCutCanBeSaved() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var it = try await beeps(in: folder), refused: [String] = []
    try await film(folder.appending(path: "over.mp4"), red: 200, green: 20, blue: 20, seconds: 3)
    for fps in [24000.0 / 1001, 25, 30000.0 / 1001, 29.983, 30, 60] {
        for speed in [0.5, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2] {
            it.finish.speed = speed
            for round in 0..<3 {
                func edge(_ at: Double) -> Double { (at * fps).rounded() / fps }
                let pieces = (0..<7).map { n in Piece(clip: 0, span: Span(edge(Double(n) + 0.13 * Double(round + 1)), edge(Double(n) + 0.5 + 0.11 * Double(round)))) }
                let plan = CutPlan(pieces: pieces, speed: speed)
                // Another picture on top, up to the very end.
                it.videoLayers = round == 2 ? [InsetVideo(file: "over.mp4", start: plan.length - 1.37, length: 1.37, scale: 1)] : []
                let cut = try await CutVideo.build(it, plan: plan, folder: folder, painter: CaptionPainter(), finish: it.finish, shortSide: 240)
                let whole = CMTimeRange(start: .zero, duration: try await cut.asset.load(.duration))
                if try await !cut.video.isValid(for: cut.asset, timeRange: whole, validationDelegate: nil) { refused.append("\(fps) \(speed)x \(round)") }
                #expect(abs(whole.duration.seconds - plan.length) < 0.001)
            }
        }
    }
    #expect(refused.isEmpty, "\(refused)")
}
