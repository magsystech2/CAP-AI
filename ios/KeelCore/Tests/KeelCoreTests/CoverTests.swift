@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import KeelCore

@Test func coverPutsTheTitleOnTheChosenFrame() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let project = try await silentProject(folder)
    let (video, plan) = try await CutVideo.bare(project, folder: folder)
    #expect(plan.length > 0)
    let frame = try await video.frame(at: 0.5)
    _ = try await video.frame(at: 9999) // past the end gives the last picture
    var cover = Cover()
    #expect(cover.paint(on: frame) === frame) // no title, same picture
    cover.title.text = "   "
    #expect(cover.paint(on: frame) === frame)
    cover.title.text = "Lid that keeps coffee hot"
    let titled = try #require(cover.paint(on: frame))
    #expect(titled.width == frame.width && titled.height == frame.height)
    func bytes(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 64 * 64 * 4)
        CGContext(data: &out, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
            .draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        return out
    }
    #expect(bytes(titled) != bytes(frame))
}

@Test func coverIsKeptWithTheProjectAndOldProjectsHaveNone() throws {
    var made = project(.silent(4))
    var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
    old["cover"] = nil
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: old)).cover == nil)
    made.cover = Cover(at: 2)
    made.cover?.title.text = "Hot until noon"
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(made)).cover == made.cover)
}
