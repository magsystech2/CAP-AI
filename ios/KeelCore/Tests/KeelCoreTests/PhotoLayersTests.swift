@preconcurrency import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import KeelCore

private let space = CGColorSpace(name: CGColorSpace.sRGB)!

/// A made-up photo: a sky with a mark, a ground with stripes. Nothing to license.
private func scene(_ width: Int, _ height: Int) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let w = Double(width), h = Double(height)
    context.setFillColor(CGColor(srgbRed: 0.45, green: 0.65, blue: 0.9, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    context.setFillColor(CGColor(srgbRed: 0.3, green: 0.45, blue: 0.25, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h / 2))
    // One mark far away, one close by.
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: w * 0.48, y: h * 0.7, width: w * 0.04, height: h * 0.05))
    context.fill(CGRect(x: w * 0.48, y: h * 0.05, width: w * 0.04, height: h * 0.05))
    return context.makeImage()!
}

private func pixels(_ image: CIImage, _ width: Int, _ height: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: width * height * 4)
    CIContext().render(image, toBitmap: &out, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8, colorSpace: space)
    return out
}

/// The middle of the white mark in rows `from..<to`, as a share of the width.
private func mark(_ pixels: [UInt8], _ width: Int, _ height: Int, from: Double, to: Double) -> Double? {
    var sum = 0.0, count = 0.0
    for row in Int(from * Double(height))..<Int(to * Double(height)) { for column in 0..<width where pixels[(row * width + column) * 4] > 200 && pixels[(row * width + column) * 4 + 2] > 230 { sum += Double(column); count += 1 } }
    return count > 0 ? sum / count / Double(width) : nil
}

/// The camera turns around the middle: near things go one way, far ones the other.
@Test(arguments: [(360, 640), (640, 360), (400, 400)]) func nearAndFarMoveApart(_ width: Int, _ height: Int) throws {
    let size = CGSize(width: width, height: height), layers = try #require(PhotoLayers(CIImage(cgImage: scene(width, height)), size: size, near: nil))
    func seen(_ share: Double) throws -> [UInt8] { pixels(try #require(layers.draw(share)), width, height) }
    let first = try seen(0), last = try seen(1)
    let far = try #require(mark(last, width, height, from: 0.1, to: 0.5)) - #require(mark(first, width, height, from: 0.1, to: 0.5))
    let near = try #require(mark(last, width, height, from: 0.6, to: 1)) - #require(mark(first, width, height, from: 0.6, to: 1))
    #expect(near * far < 0 && abs(near - far) > 0.04, "near \(near), far \(far)")
    // No edge ever shows.
    for step in 0...8 {
        let now = try seen(Double(step) / 8)
        #expect(stride(from: 3, to: now.count, by: 4).allSatisfy { now[$0] > 250 })
        for corner in [0, width - 1, (height - 1) * width, height * width - 1] { #expect(now[corner * 4 + 2] > 40) }
    }
}

/// A photo's own depth has to survive the way through its film.
@Test func depthTravelsInTheFilm() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    // Upright, near at the bottom left.
    let wide = 192, tall = 256
    var raw = [Float](repeating: 0, count: wide * tall)
    for row in 0..<tall { for column in 0..<wide { raw[row * wide + column] = 0.3 + 2 * Float(row) / 256 + (column < 60 ? 1 : 0) } }
    let depth = try #require(PhotoDepth(raw: raw, width: wide, height: tall, inMeters: false)), film = folder.appending(path: "a.mp4")
    _ = try await Still.film(scene(720, 960), to: film, depth: depth)
    let kept = try #require(try await Still.depth(AVURLAsset(url: film)))
    #expect(kept == depth.packed && kept.count < 25_000)
    let gray = pixels(try #require(PhotoDepth.picture(kept, size: CGSize(width: 300, height: 400))), 300, 400)
    func near(_ column: Int, _ row: Int) -> Int { Int(gray[(row * 300 + column) * 4]) }
    #expect(near(30, 380) > near(270, 380) + 15 && near(270, 380) > near(270, 40) + 60, "\(near(30, 380)), \(near(270, 380)), \(near(270, 40))")
    // Films of other photos have none.
    let plain = folder.appending(path: "b.mp4")
    _ = try await Still.film(scene(720, 960), to: plain)
    #expect(try await Still.depth(AVURLAsset(url: plain)) == nil)
}

/// The whole way: a photo, its film, and frames of the finished video.
@Test func aPhotoMovesInThreeDimensions() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    let info = try await Still.film(scene(720, 1280), to: folder.appending(path: "a.mp4"), length: Template.photo3D.filmLength([]))
    func frames(_ template: Template, _ seconds: [Double]) async throws -> [[UInt8]] {
        let project = try #require(template.make([], media: [Template.Media(file: "a.mp4", info: info)], sound: false)), plan = project.plan
        let cut = try await CutVideo.build(project, plan: plan, folder: folder, painter: CaptionPainter(project, plan: plan, folder: folder), finish: project.finish, shortSide: 360)
        #expect(abs(cut.duration - (template.move?.length ?? 0)) < 0.05)
        let maker = AVAssetImageGenerator(asset: cut.asset)
        (maker.videoComposition, maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (cut.video, .zero, .zero)
        var out: [[UInt8]] = []
        for second in seconds { out.append(pixels(CIImage(cgImage: try await maker.image(at: CMTime(seconds: second, preferredTimescale: 600)).image), 360, 640)) }
        return out
    }
    let deep = try await frames(.photo3D, [0, 5.9]), flat = try await frames(.breathe, [2, 4]), plain = try await frames(.beatCut, [0])
    /// How far apart the near and the far mark have moved.
    func apart(_ frames: [[UInt8]]) throws -> Double {
        func moved(_ from: Double, _ to: Double) throws -> Double { try #require(mark(frames[1], 360, 640, from: from, to: to)) - #require(mark(frames[0], 360, 640, from: from, to: to)) }
        return try abs(moved(0.6, 1) - moved(0.1, 0.5))
    }
    #expect(try apart(deep) > 0.04 && apart(flat) < 0.01)
    // The colors stay the photo's own.
    func color(_ frame: [UInt8], _ row: Int) -> [Double] {
        (0..<3).map { part in
            var sum = 0
            for y in row..<row + 20 { for x in 160..<200 { sum += Int(frame[(y * 360 + x) * 4 + part]) } }
            return Double(sum) / 800
        }
    }
    for row in [256, 384] { for (one, other) in zip(color(deep[0], row), color(plain[0], row)) { #expect(abs(one - other) < 4, "\(color(deep[0], row)) instead of \(color(plain[0], row))") } }
}
