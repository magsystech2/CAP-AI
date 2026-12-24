import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import KeelCore

/// A soft scene in color, or in faded gray.
private func scene(gray: Bool) -> CGImage {
    let size = CGRect(x: 0, y: 0, width: 600, height: 800)
    var image = CIFilter(name: "CIRadialGradient", parameters: [kCIInputCenterKey: CIVector(x: 300, y: 500), "inputRadius0": 40, "inputRadius1": 520, "inputColor0": CIColor(red: 0.95, green: 0.7, blue: 0.3), "inputColor1": CIColor(red: 0.1, green: 0.2, blue: 0.5)])!.outputImage!.cropped(to: size)
    if gray { image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 0.55, kCIInputBrightnessKey: 0.08]).cropped(to: size) }
    return CIContext().createCGImage(image, from: size, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))!
}

private func pixels(_ image: CGImage) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
    CIContext().render(CIImage(cgImage: image), toBitmap: &out, rowBytes: image.width * 4, bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    return out
}
/// How far apart red, green and blue are, on average.
private func color(_ image: CGImage) -> Double {
    let p = pixels(image)
    return stride(from: 0, to: p.count, by: 4).reduce(0.0) { $0 + Double(max(p[$1], p[$1 + 1], p[$1 + 2]) - min(p[$1], p[$1 + 1], p[$1 + 2])) } / Double(p.count / 4)
}

@Test func looksKeepTheSizeAndTakeTheColorAway() async throws {
    let photo = scene(gray: false)
    #expect(color(photo) > 40)
    let mono = try await PhotoFix.apply([.blackAndWhite], to: photo)
    #expect(mono.width == 600 && mono.height == 800 && color(mono) < 3)
    let old = try await PhotoFix.apply([.oldPhoto], to: photo)
    #expect(old.width == 600 && old.height == 800 && color(old) < 30 && pixels(old) != pixels(mono))
    let same = try await PhotoFix.apply([], to: photo)
    #expect(pixels(same) == pixels(photo))
}

@Test func restoreBringsBackContrast() async throws {
    let faded = scene(gray: true), better = try await PhotoFix.apply([.restore], to: faded)
    #expect(better.width == 600 && better.height == 800)
    let before = pixels(faded), after = pixels(better)
    func spread(_ p: [UInt8]) -> Int { let reds = stride(from: 0, to: p.count, by: 4).map { p[$0] }.sorted(); return Int(reds[reds.count * 98 / 100]) - Int(reds[reds.count * 2 / 100]) }
    #expect(spread(after) > spread(before) + 15)
}

@Test func colorizeAddsColorToGrayPhotosOnly() async throws {
    let model = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Keel/Colorize/DDColorTiny.mlpackage").standardizedFileURL
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixer = PhotoFixer(colorizeStore: ColorizeModelStore(modelURL: model, spec: .ddcolorTiny, cacheDirectory: folder))
    let gray = scene(gray: true)
    #expect(await fixer.analyze(gray).offersColorize)
    #expect(await !fixer.analyze(scene(gray: false)).offersColorize)
    let made = try await PhotoFix.apply([.colorize], to: gray, with: fixer)
    #expect(made.width == 600 && made.height == 800 && color(made) > color(gray) + 3)
}
