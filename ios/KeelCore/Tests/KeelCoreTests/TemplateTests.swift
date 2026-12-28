@preconcurrency import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import KeelCore

/// A made-up landscape: sky, sun and hills. Nothing to license.
private func scenery(_ index: Int, _ width: Int = 1080, _ height: Int = 1440) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let w = Double(width), h = Double(height)
    func color(_ hex: Int) -> CGColor { CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1) }
    let skies = [(0xFF9A5A, 0xFFE0A3), (0x3A7BD5, 0xBFE6FF), (0x6A4C93, 0xFF8FA3), (0x0F9B8E, 0xD6F5C6), (0x1B2A49, 0x5C7AEA), (0xF25F5C, 0xFFE066), (0x247BA0, 0xF3FFBD)]
    let hills = [[0x8C3B2E, 0x5E2430, 0x2E1525], [0x4F8A5B, 0x2F6B4F, 0x17413A], [0x5B3A78, 0x3B2459, 0x1F1238], [0x2B7A62, 0x1C5B52, 0x0E3A3A], [0x26375F, 0x182544, 0x0C142B], [0xB5443F, 0x7D2E3A, 0x43182A], [0x1F6E5A, 0x18504A, 0x0E3134]]
    let at = index % skies.count
    context.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [color(skies[at].0), color(skies[at].1)] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.3), options: .drawsAfterEndLocation)
    let sun = CGPoint(x: w * (0.25 + 0.5 * Double(index * 37 % 100) / 100), y: h * (0.55 + 0.2 * Double(index * 61 % 100) / 100)), r = w * 0.11
    context.setFillColor(CGColor(gray: 1, alpha: 0.18)); context.fillEllipse(in: CGRect(x: sun.x - r * 1.6, y: sun.y - r * 1.6, width: r * 3.2, height: r * 3.2))
    context.setFillColor(CGColor(srgbRed: 1, green: 0.97, blue: 0.88, alpha: 1)); context.fillEllipse(in: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2))
    for (layer, hill) in hills[at].enumerated() {
        let base = h * (0.42 - 0.13 * Double(layer)), phase = Double(index) * 1.7 + Double(layer) * 2.1
        context.move(to: .zero)
        for step in 0...80 { let x = w * Double(step) / 80; context.addLine(to: CGPoint(x: x, y: base + h * 0.05 * sin(phase + 5 * x / w) + h * 0.025 * sin(phase * 2 + 11 * x / w))) }
        context.addLine(to: CGPoint(x: w, y: 0)); context.closePath()
        context.setFillColor(color(hill)); context.fillPath()
    }
    return context.makeImage()!
}

/// Which real photos, by number in the PHOTOS folder, suit each sample.
/// From Unsplash, under its license, 00 to 13: esiS_AcHpc4 Z8F4307F5hE qrs6vFA6U24 pbKUfruKifE HVTVOWDKTCk s1oMlP-RlqU Sm1fk02CzOs
/// x9lwjdZ7IO8 d8s13D29QiE poH6OvcEeXE leGZJdU9j90 1mBMX9lgWs0 HRfnyL6AO-A c7ceNXAOIh0
private func photos(_ template: Template) -> [Int] {
    switch template {
    case .photoWords: [4, 0]
    case .storyText: [3, 1, 2, 0]
    case .photoDump: [0, 13, 6, 5, 1, 7, 4, 9, 2, 3]
    case .filmCuts: [4, 5, 0, 3, 6, 1, 2]
    case .recap: [2, 4, 8, 5, 6, 10, 0]
    case .oneDay: [12, 6, 3, 2, 5]
    case .peopleFirst: [2, 0, 4, 1, 0]
    case .threeWords: [0, 4, 12]
    case .beforeAfter: [3, 4]
    case .list: [2, 1, 3, 0, 5, 6]
    case .quote: [3]
    case .bigWords: [1, 4, 0, 5, 7, 2, 3, 6, 13, 10]
    case .birthday: [8, 9, 2, 6, 1, 0]
    case .holiday: [10, 11, 7, 9, 5, 10]
    case .product: [12, 13, 12, 13, 12]
    case .reveal: [4]
    case .glowUp: [6]
    case .heartbeat: [7]
    case .orbit: [2]
    case .beatDrop: [5]
    case .memory: [1]
    case .starfall: [0]
    case .spinDrop: [12]
    case .spotlight: [9]
    case .drift: [4]
    case .slowBurn: [0]
    case .goldenHour: [2]
    case .moonrise: [3]
    case .pulse: [7]
    case .breathe: [6]
    case .ripple: [4]
    case .flashback: [1]
    case .beatCut: [5]
    case .handheld: [2]
    case .dreamFloat: [6]
    case .vertigo: [4]
    }
}

private func filled(_ template: Template, _ folder: URL, texts: [String]? = nil, real: URL? = nil, wide: Bool = false) async throws -> Project {
    let texts = texts ?? template.lines.map(\.text)
    var media: [Template.Media] = []
    // Each sample starts with a picture of its own.
    let first = Template.allCases.firstIndex(of: template) ?? 0
    for index in 0..<template.room(texts) {
        let file = "\(template.rawValue)-\(index).mp4"
        let chosen = photos(template), drawn = index % 4 == 3 ? scenery(index + first, 1440, 1080) : scenery(index + first)
        let picture = try real.map { try #require(Still.picture($0.appending(path: String(format: "%02d.jpg", chosen[index % chosen.count])))) } ?? drawn
        let info = try await Still.film(picture, to: folder.appending(path: file), length: template.filmLength(texts))
        media.append(Template.Media(file: file, info: info))
    }
    return try #require(template.make(texts, media: template.pictures(texts).map { media[$0] }, sound: false, wide: wide))
}

@Test(arguments: Template.allCases) func everyTemplateMakesAnOrdinaryProject(_ template: Template) throws {
    let texts = template.lines.map(\.text), slots = template.slots(texts)
    // Photos, a long video, one shorter than its place, and one that starts at 60 frames a second.
    let kinds = [SourceInfo(duration: 4, width: 1080, height: 1440, fps: 30), SourceInfo(duration: 600, width: 1920, height: 1080, fps: 29.97), SourceInfo(duration: 0.4, width: 720, height: 1280, fps: 30), SourceInfo(duration: 9, width: 1080, height: 1920, fps: 60)]
    let media = slots.indices.map { Template.Media(file: "\($0).mp4", info: kinds[$0 % kinds.count]) }
    let made = try #require(template.make(texts, media: media, sound: true))
    let plan = made.plan
    #expect(plan.pieces.map(\.clip) == Array(slots.indices))
    for (piece, (slot, item)) in zip(plan.pieces, zip(slots, media)) { #expect(abs(piece.span.length - min(slot.length, item.info.duration)) < 0.07) }
    #expect(made.overlays.count == (template == .bigWords ? slots.count : template == .threeWords ? 6 : template.lines.filter { !$0.text.isEmpty }.count))
    for overlay in made.overlays { #expect(plan.output(at: overlay.start) < plan.length && plan.output(at: overlay.start) + overlay.length < plan.length + 0.3) }
    #expect(made.take.isQuiet && !made.hasTranscript)
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(made)) == made)
    // Reordering, removing and splitting still work on it.
    var edited = made
    edited.moveScenes(IndexSet(integer: 0), to: slots.count)
    #expect(edited.plan.pieces.last?.clip == 0 && abs(edited.plan.length - plan.length) < 0.01)
    guard slots.count > 1 else { return }
    edited.keep(edited.scenes[0], false)
    #expect(edited.plan.pieces.count == slots.count - 1)
    // Words go with their own picture, and a title over everything stays.
    for (index, overlay) in made.overlays.enumerated() {
        let before = made.shown(overlay, in: plan), after = edited.shown(overlay, in: edited.plan)
        #expect(before != nil && before!.end <= plan.length + 0.01)
        if overlay.hold == .all { #expect(after?.start == 0 && abs(after!.end - edited.plan.length) < 0.01) }
        else if template == .bigWords { #expect((after == nil) == (index == 1)) }
    }
    // At another speed the words still end with their pictures.
    var fast = made
    fast.finish.speed = 1.5
    let endsEarly: [Template] = [.photoWords, .storyText, .filmCuts]
    if let last = fast.overlays.last, !endsEarly.contains(template) { #expect(abs((fast.shown(last, in: fast.plan)?.end ?? 0) - (template == .photoDump ? 1.6 / 1.5 : fast.plan.length)) < 0.05) }
    #expect(template.make(texts, media: Array(media.dropLast()), sound: true) == nil)
}

@Test func templateWordsFitAndEmptyOnesDisappear() throws {
    let line = Template.bigWords.lines[0]
    #expect(Template.fit("GO", line) > 0.3)
    #expect(Template.fit("UNBELIEVABLY", line) < line.size * 0.6)
    #expect(Template.bigWords.slots(["one two three"]).count == 3 && Template.bigWords.slots([""]).count == 1)
    #expect(Template.bigWords.slots([String(repeating: "word ", count: 40)]).count == 10)
    let info = SourceInfo(duration: 4, width: 1080, height: 1440, fps: 30)
    let made = try #require(Template.product.make(["Mug", "", " ", "$9", ""], media: (0..<5).map { .init(file: "\($0)", info: info) }, sound: false))
    #expect(made.overlays.map(\.text) == ["Mug", "$9"])
}

@Test func aProjectFromANewerTemplateStillOpens() throws {
    let info = SourceInfo(duration: 4, width: 1080, height: 1440, fps: 30)
    let made = try #require(Template.product.make(["Mug"], media: (0..<5).map { .init(file: "\($0)", info: info) }, sound: false))
    var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
    saved["template"] = "somethingNew"
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: saved)).template == nil)
}

@Test func photosTurnUprightAndTemplatesExport() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    // A photo stored on its side comes out upright.
    let url = folder.appending(path: "side.jpg")
    let out = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(out, scenery(0, 1200, 800), [kCGImagePropertyOrientation: 6] as CFDictionary)
    #expect(CGImageDestinationFinalize(out))
    let picture = try #require(Still.picture(url))
    #expect(picture.width == 800 && picture.height == 1200)
    #expect(Still.picture(folder.appending(path: "none.jpg")) == nil)

    // A template of photos and one real video, half the size, all the way to a file.
    var made = try await filled(.photoDump, folder)
    try await film(folder.appending(path: "moving.mp4"), red: 230, green: 30, blue: 30, seconds: 3)
    let info = try await Media.info(AVURLAsset(url: folder.appending(path: "moving.mp4")))
    let texts = Template.photoDump.lines.map(\.text)
    var media = made.clips.map { Template.Media(file: $0.file, info: $0.info) }
    media[2] = .init(file: "moving.mp4", info: info)
    made = try #require(Template.photoDump.make(texts, media: media, sound: false))
    let plan = made.plan
    let cut = try await CutVideo.build(made, plan: plan, folder: folder, painter: CaptionPainter(made, plan: plan, folder: folder), finish: made.finish, shortSide: 360)
    #expect(cut.size == CGSize(width: 360, height: 640))
    let file = folder.appending(path: "out.mp4")
    try await cut.export(to: file) { _ in }
    let asset = AVURLAsset(url: file)
    #expect(abs(try await asset.load(.duration).seconds - plan.length) < 0.1)
    let red = try await color(asset, at: 2.35)
    #expect(red[0] > 150 && red[1] < 90 && red[2] < 90)
    // The untouched originals play without the design.
    let plain = try await CutVideo.build(made, plan: made.original, folder: folder, painter: CaptionPainter(), finish: Finish(), shortSide: 360, styled: false)
    #expect(plain.size != cut.size)
}

@Test func theBlurHasNoDarkEdge() throws {
    let size = CGSize(width: 540, height: 960)
    let stage = Stage(.photoDump, size: size)
    let frame = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 800))
    let shot = Stage.Shot(dressing: Dressing(.card, .cut), placed: Placing(turn: .identity, size: size, zoom: 1, focus: CGPoint(x: 0.5, y: 0.5), finish: Finish()), index: 0, length: 1)
    let out = stage.draw(shot, frame, at: 0.5, now: 0.5, before: nil)
    func light(_ x: Double, _ y: Double) -> Int {
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(out, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Int(pixel[0])
    }
    let inside = light(270, 20)
    for (x, y) in [(0.0, 20.0), (539, 20), (270, 0), (270, 959), (539, 959)] { #expect(abs(light(x, y) - inside) < 6) }
}

@Test func lettersShowTheVideoAndWordsComeOneByOne() throws {
    let size = CGSize(width: 360, height: 640), red = CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: size))
    let info = SourceInfo(duration: 4, width: 1080, height: 1440, fps: 30)
    var it = try #require(Template.quote.make(["one two three four", ""], media: [.init(file: "a", info: info)], sound: false))
    it.overlays[0].back = .photo
    it.overlays[0].size = 0.46
    let painter = CaptionPainter(it, plan: it.plan, folder: .temporaryDirectory), context = CIContext()
    /// The share of the picture that is red.
    func share(_ time: Double) -> Double {
        var pixels = [UInt8](repeating: 0, count: 360 * 640 * 4)
        context.render(painter.paint(red, at: time, size: size), toBitmap: &pixels, rowBytes: 360 * 4, bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Double(stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 128 }.count) / Double(360 * 640)
    }
    let first = share(0.25), second = share(0.6), all = share(2.5)
    #expect(first > 0.02 && second > first && all > second && all > 0.25 && all < 0.8)
    #expect(share(3.99) > 0.95)
    // Letters stay readable when the picture is black.
    let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
    var pixels = [UInt8](repeating: 0, count: 360 * 640 * 4)
    context.render(painter.paint(black, at: 2.5, size: size), toBitmap: &pixels, rowBytes: 360 * 4, bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    #expect(pixels.enumerated().contains { $0.offset % 4 == 0 && $0.element > 90 })
}

@Test(arguments: PhotoMove.allCases) func movesNeverShowAnEdge(_ move: PhotoMove) {
    let size = CGSize(width: 90, height: 160), context = CIContext()
    let white = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
    for step in 0...60 {
        let camera = move.camera(Double(step) / 60, aspect: 9 / 16)
        #expect(camera.scale + 0.0001 >= PhotoMove.cover(camera, aspect: 9 / 16) && camera.scale < 2.5)
    }
    // An edge would leave a clear corner.
    for step in 0...10 {
        var pixels = [UInt8](repeating: 0, count: 90 * 160 * 4)
        context.render(move.draw(white, share: Double(step) / 10, size: size), toBitmap: &pixels, rowBytes: 360, bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        for corner in [0, 89, 159 * 90, 159 * 90 + 89] { #expect(pixels[corner * 4 + 3] > 250) }
    }
}

/// The curl of a script "j" reaches past the room the font asks for. It was cut off, with a stray dot left beside it.
@Test(arguments: ["just a quiet", "just another", "jolly", "golf"]) func scriptLettersKeepTheirCurls(_ text: String) throws {
    let lines = Template.storyText.lines, photo = SourceInfo(duration: 9, width: 1080, height: 1440, fps: 30)
    let media = Template.storyText.slots(lines.map(\.text)).indices.map { Template.Media(file: "\($0).mp4", info: photo) }
    var word = try #require(Template.storyText.make(lines.map(\.text), media: media, sound: false)?.overlays.first { $0.face == .script })
    word.text = text; word.motion = .none
    word.size = Template.fit(text, lines[1])
    let size = CGSize(width: 1080, height: 1920), picture = try #require(CaptionPainter().image(word, size: size)), wide = Int(picture.extent.width), tall = Int(picture.extent.height)
    var pixels = [UInt8](repeating: 0, count: wide * tall * 4)
    CIContext().render(picture, toBitmap: &pixels, rowBytes: wide * 4, bounds: picture.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    func ink(_ x: Int) -> Int { (0..<tall).count { pixels[($0 * wide + x) * 4] > 90 } }
    #expect(ink(0) == 0 && ink(wide - 1) == 0, "a letter is cut off at the side")
    // The letters themselves stay inside the video.
    let used = (0..<wide).filter { ink($0) > 0 }, left = picture.extent.minX + Double(used.first ?? 0), right = picture.extent.minX + Double(used.last ?? 0)
    #expect(left >= 8 && right <= size.width - 8, "a letter leaves the picture: \(left) to \(right)")
}

/// Makes the samples the app shows. Run by hand: SAMPLES=/some/folder PHOTOS=/folder/of/00.jpg... ONLY=birthday,list swift test --filter makeSamples
@Test(.enabled(if: ProcessInfo.processInfo.environment["SAMPLES"] != nil), arguments: Template.allCases.filter { ProcessInfo.processInfo.environment["ONLY"].map { $0.split(separator: ",").map(String.init) }?.contains($0.rawValue) ?? true }) func makeSamples(_ template: Template) async throws {
    let out = URL(filePath: ProcessInfo.processInfo.environment["SAMPLES"]!), folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    var made = try await filled(template, folder, real: ProcessInfo.processInfo.environment["PHOTOS"].map { URL(filePath: $0) }, wide: ProcessInfo.processInfo.environment["WIDE"] != nil)
    // SHAPE=16:9 or 1:1 shows what happens when someone changes the shape afterward.
    if let shape = ProcessInfo.processInfo.environment["SHAPE"].flatMap(Finish.Shape.init) { made.finish.shape = shape }
    let plan = made.plan
    let cut = try await CutVideo.build(made, plan: plan, folder: folder, painter: CaptionPainter(made, plan: plan, folder: folder), finish: made.finish, shortSide: 540)
    try await cut.export(to: out.appending(path: "template-\(template.rawValue).mp4")) { _ in }
}

@Test(arguments: Template.allCases.filter(\.suitsWide)) func wideTemplatesKeepUprightPhotosWhole(_ template: Template) throws {
    let texts = template.lines.map(\.text), slots = template.slots(texts)
    let upright = SourceInfo(duration: 6, width: 1080, height: 1440, fps: 30), sideways = SourceInfo(duration: 6, width: 1440, height: 1080, fps: 30)
    let media = slots.indices.map { Template.Media(file: "\($0).mp4", info: $0 % 2 == 0 ? upright : sideways) }
    let wide = try #require(template.make(texts, media: media, sound: false, wide: true)), tall = try #require(template.make(texts, media: media, sound: false))
    #expect(wide.finish.shape == .wide && tall.finish.shape == .tall)
    #expect(wide.overlays.map(\.text) == tall.overlays.map(\.text) && wide.plan.length == tall.plan.length)
    for (at, clip) in wide.clips.enumerated() {
        let layout = slots[at].dressing.layout, filled = layout == .full || layout == .develop
        #expect(clip.dressing?.layout == (at % 2 == 0 && filled ? .card : layout))
    }
    #expect(tall.clips.map(\.dressing) == slots.map(\.dressing))
    for overlay in wide.overlays { #expect(overlay.y - overlay.size / 2 > 0 && overlay.y + overlay.size / 2 < 1) }
}

@Test func newWordsGoBelowTheOnesOnScreen() {
    let size = CGSize(width: 202, height: 360)
    let first = Overlay(kind: .text, text: "Your text", size: 0.09, start: 0), next = Overlay(kind: .text, text: "Your text", size: 0.09, start: 1)
    #expect(CaptionPainter.place(for: next, among: [], in: size) == next.y)
    // A line is 1.2 times its size, and three lines need more room than one.
    let below = CaptionPainter.place(for: next, among: [first], in: size)
    var tall = first
    tall.text = "one\ntwo\nthree"
    #expect(below - first.y > 0.09 * 202 / 360 * 1.2)
    #expect(CaptionPainter.place(for: next, among: [tall], in: size) > below)
    // Beside it, or with no room left, it stays.
    var aside = first
    aside.x = 0.1
    #expect(CaptionPainter.place(for: next, among: [aside], in: size) == next.y)
    let full = stride(from: 0.05, through: 0.95, by: 0.05).map { y in var it = first; it.y = y; return it }
    #expect(CaptionPainter.place(for: next, among: full, in: size) == next.y)
}

/// Where the letters are, or the box round them, as shares of the picture from its top left.
private func ink(_ overlay: Overlay, _ size: CGSize) throws -> CGRect {
    var bare = overlay
    if bare.back == .shadow || bare.back == .outline { bare.back = .plain }
    bare.motion = .none
    let picture = try #require(CaptionPainter().image(bare, size: size)), box = picture.extent.integral
    let wide = Int(box.width), tall = Int(box.height)
    var pixels = [UInt8](repeating: 0, count: wide * tall * 4)
    CIContext(options: [.useSoftwareRenderer: true]).render(picture, toBitmap: &pixels, rowBytes: wide * 4, bounds: box, format: .RGBA8, colorSpace: nil)
    var (left, right, top, bottom) = (wide, 0, tall, 0)
    for y in 0..<tall { for x in 0..<wide where pixels[(y * wide + x) * 4 + 3] > 60 { (left, right, top, bottom) = (min(left, x), max(right, x + 1), min(top, y), max(bottom, y + 1)) } }
    return CGRect(x: (box.minX + Double(left)) / size.width, y: (size.height - box.maxY + Double(top)) / size.height, width: Double(right - left) / size.width, height: Double(bottom - top) / size.height)
}

private let phonePhoto = SourceInfo(duration: 9, width: 1080, height: 1440, fps: 30)
private func made(_ template: Template, _ texts: [String]) throws -> Project {
    try #require(template.make(texts, media: template.slots(texts).map { _ in Template.Media(file: "a.mp4", info: phonePhoto) }, sound: false))
}

/// TikTok, Reels and Shorts draw their own words and buttons over a tall video: the top 11%, the bottom 22%, and the right 16% between 42% and 78%.
@Test(arguments: Template.allCases.filter { $0 != .photoWords }) func wordsStayClearOfTheAppsButtons(_ template: Template) throws {
    let long = "A few more words than most people write"
    for texts in [template.lines.map(\.text), template.lines.map { _ in long }] {
        for overlay in try made(template, texts).overlays {
            let ink = try ink(overlay, CGSize(width: 540, height: 960)), place = "\(overlay.text): \(ink)"
            #expect(ink.minY > 0.11 && ink.maxY < 0.78, "\(place)")
            #expect(ink.minX > 0.01 && ink.maxX < 0.99, "\(place)")
            // A long title in the middle of the list may reach under the buttons.
            if template.startsAtTop, !(template == .list && overlay.text == long && overlay.size > 0.1) { #expect(ink.maxY < 0.42 || ink.maxX < 0.84, "\(place)") }
        }
    }
}

/// The first line and the smaller second one don't touch, and neither reaches the print below them.
@Test(arguments: [Template.birthday, .holiday, .oneDay]) func theHeaderHasRoomForBothLines(_ template: Template) throws {
    let words = try made(template, template.lines.map(\.text)).overlays
    let first = try ink(words[0], CGSize(width: 540, height: 960))
    for line in words.dropFirst() {
        let second = try ink(line, CGSize(width: 540, height: 960))
        #expect(second.minY > first.maxY + 0.005 && second.maxY < 0.29, "\(line.text): \(first) \(second)")
    }
}

@Test(arguments: Template.allCases.filter(\.startsAtTop)) func otherShapesPutTheWordsAtBothEdges(_ template: Template) throws {
    let texts = template.lines.map { $0.text.isEmpty ? "Something" : $0.text }
    var it = try made(template, texts)
    let tall = it.overlays, lines = template.lines
    #expect(tall.allSatisfy { $0.home == nil } && it.clips.contains { $0.dressing?.wordsOnTop == true })
    for shape in [Finish.Shape.wide, .square, .portrait, .original] {
        it.finish.shape = shape
        #expect(zip(it.overlays, lines).allSatisfy { $0.y == $1.elsewhere ?? $1.y })
    }
    it.finish.shape = .tall
    #expect(it.overlays == tall)
    // Words someone moved stay where they put them, in every shape.
    it.overlays[0].y = 0.6
    it.finish.shape = .wide
    #expect(it.overlays[0].y == 0.6)
    it.overlays[1].y = 0.7
    it.finish.shape = .tall
    #expect(it.overlays[0].y == 0.6 && it.overlays[1].y == 0.7 && it.overlays.allSatisfy { $0.home == nil })
}

/// A project made before the words went to the top opens with the look it had.
@Test(arguments: Template.allCases.filter(\.startsAtTop)) func olderProjectsKeepTheirLook(_ template: Template) throws {
    let new = try made(template, template.lines.map { $0.text.isEmpty ? "Something" : $0.text })
    var saved = new
    for at in saved.overlays.indices { saved.overlays[at].y = template.lines[at].elsewhere ?? template.lines[at].y }
    let written = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
    let before = written.replacingOccurrences(of: #","wordsOnTop":(true|false)|"wordsOnTop":(true|false),|"wordsOnTop":(true|false)"#, with: "", options: .regularExpression)
    #expect(before != written && !before.contains("wordsOnTop"))
    var old = try JSONDecoder().decode(Project.self, from: Data(before.utf8))
    #expect(old.clips.allSatisfy { $0.dressing?.wordsOnTop == nil })
    let words = old.overlays
    for shape in [Finish.Shape.wide, .tall, .square, .tall] {
        old.finish.shape = shape
        #expect(old.overlays == words)
    }
}
