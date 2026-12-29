import CoreImage
import Foundation
import Testing
@testable import KeelCore

private func video(music: Bool = false) -> Project {
    let words = "Hello and welcome. The music was loud and the room got darker.".split(separator: " ").enumerated().map { Word(id: $0.offset, text: String($0.element), start: Double($0.offset) * 0.4, end: Double($0.offset) * 0.4 + 0.4) }
    var project = Project(title: "Test", clip: Clip(file: "a.mov", info: SourceInfo(duration: 5, width: 1080, height: 1920, fps: 30)), take: Take(words: words, duration: 5), hasTranscript: true, hearsFillers: false)
    if music { project.sounds = [Sound(kind: .music, title: "Tune", file: "a.m4a", volume: 0.4)] }
    return project
}

private let plain = video()

/// What a request does by its words alone, and what it leaves for the model.
private func asked(_ request: String, _ start: Project = plain, _ prepare: (inout Project) -> Void = { _ in }) -> (project: Project, rest: String?, notes: [String]) {
    var project = start
    prepare(&project)
    let (wishes, rest) = WishReader.sort(request, for: project)
    var notes: [String] = []
    for wish in wishes { if case .no(let why) = wish { notes.append(why) }; wish.apply(to: &project) }
    return (project, rest, notes)
}
private func brightness(_ request: String, from dial: Double = 0) -> Int {
    Int((asked(request) { $0.finish.brightness = dial * 0.2 }.project.finish.brightness * 500).rounded())
}

@Test(arguments: [
    ("Make it brighter", 40), ("brighter", 40), ("Please make the video a bit brighter.", 20), ("can you make it much brighter", 80), ("make it as bright as possible", 100),
    ("Make it brighter, but not too much", 20), ("make it darker", -40), ("it's too dark", 40), ("the picture is too bright", -40), ("less bright", -40), ("not bright enough", 40), ("Make it a little less dark", 20),
    ("brightness 30", 30), ("set the brightness to 60", 60), ("increase brightness by 20%", 20), ("turn the brightness down", -40), ("50% brighter", 50), ("lighten it up", 40), ("more light", 40),
]) func readsBrightness(_ request: String, _ shown: Int) {
    #expect(brightness(request) == shown)
    #expect(asked(request).rest == nil)
}

@Test func addsToWhatIsSet() {
    #expect(brightness("make it brighter", from: 0.4) == 80)
    #expect(brightness("make it brighter", from: 0.8) == 100)
    #expect(brightness("make it darker", from: 0.4) == 0)
    #expect(brightness("normal brightness", from: 0.4) == 0)
}

@Test func readsColors() {
    #expect(asked("more contrast").project.finish.contrast == 1.1)
    #expect(asked("not enough contrast").project.finish.contrast == 1.1)
    #expect(asked("too much contrast").project.finish.contrast == 0.9)
    #expect(asked("make the colors pop").project.finish.saturation == 1.4)
    #expect(asked("more colorful").project.finish.saturation == 1.4)
    #expect(asked("Make it black and white").project.finish.saturation == 0)
    #expect(asked("Make it warmer").project.finish.warmth == 0.4)
    #expect(asked("cooler colors please").project.finish.warmth == -0.4)
    #expect(asked("it looks too yellow").project.finish.warmth == -0.4)
    #expect(asked("reset the colors") { $0.finish.brightness = 0.1; $0.finish.warmth = 1 }.project.finish.hasPlainColor)
    let many = asked("brighter, a bit warmer and with more contrast").project.finish
    #expect((many.brightness * 500).rounded() == 40 && many.warmth == 0.2 && many.contrast == 1.1)
}

@Test func readsSpeedAndZoom() {
    #expect(asked("speed it up").project.finish.speed == 1.25)
    #expect(asked("make it a bit faster").project.finish.speed == 1.1)
    #expect(asked("Slow it down").project.finish.speed == 0.8)
    #expect(asked("slow motion").project.finish.speed == 0.5)
    #expect(asked("play it at 1.5x speed").rest != nil || asked("1.5x speed").project.finish.speed == 1.5)
    #expect(asked("make it twice as fast").project.finish.speed == 2)
    #expect(asked("20% slower").project.finish.speed == 0.8)
    #expect(asked("speed 120%").project.finish.speed == 1.2)
    #expect(asked("normal speed") { $0.finish.speed = 1.5 }.project.finish.speed == 1)
    let zoomed = asked("2x zoom").project.finish
    #expect(zoomed.zoom == .push && zoomed.speed == 1)
    #expect(asked("zoom in on my face").project.finish.zoom == .push)
    #expect(asked("no zoom") { $0.finish.zoom = .both }.project.finish.zoom == .off)
    #expect(asked("a stronger zoom").project.finish.strongZoom)
}

@Test func readsShapes() {
    #expect(asked("make it vertical").project.finish.shape == .tall)
    #expect(asked("9 by 16").project.finish.shape == .tall)
    #expect(asked("4:5").project.finish.shape == .portrait)
    #expect(asked("make it wide").project.finish.shape == .wide)
    let whole = asked("make it vertical without cropping").project.finish
    #expect(whole.shape == .tall && whole.whole)
    #expect(!asked("remove the black bars") { $0.finish.whole = true }.project.finish.whole)
    #expect(asked("show the whole picture").notes.count == 1)
    #expect((asked("make the whole picture brighter").project.finish.brightness * 500).rounded() == 40)
    #expect(asked("mirror it").project.finish.mirror)
}

@Test func readsCaptions() {
    #expect(asked("bigger captions").project.look.size == .large)
    #expect(asked("the captions are too big").project.look.size == .small)
    let moved = asked("make the captions bigger and at the top").project.look
    #expect(moved.size == .large && moved.place == .top)
    let yellow = asked("yellow captions").project.look
    #expect(yellow.accent == .gold && yellow.style == .pop)
    #expect(asked("turn off the captions").project.look.style == .off)
    #expect(asked("add captions") { $0.look.style = .off }.project.look.style == .pop)
    #expect(asked("bigger captions") { $0.look.style = .off }.project.look.style == .clean)
    #expect(asked("captions in capitals").project.look.capitals)
    #expect(asked("red captions").notes.count == 1)
    #expect(asked("make it square and keep the captions").rest == nil)
    let both = asked("make the captions bigger and the video darker").project
    #expect(both.look.size == .large && both.finish.brightness < 0)
    let example = asked("Make it vertical with captions")
    #expect(example.project.finish.shape == .tall && example.project.look.style == .pop && example.rest == nil)
}

@Test func readsMusicAndSound() {
    func volume(_ request: String) -> Double? { asked(request, video(music: true)).project.sounds.first?.volume }
    #expect(volume("make the music louder") == 0.64)
    #expect(volume("lower the music") == 0.24)
    #expect(volume("the music is too loud") == 0.24)
    #expect(volume("music at 20%") == 0.2)
    #expect(volume("remove the music") == nil)
    #expect(asked("make the music louder").notes.count == 1)
    #expect(asked("lower the music when I talk", video(music: true)).project.finish.duckMusic == true)
    #expect(asked("remove the background noise").project.finish.quietPauses == true)
    #expect(asked("shorter pauses").project.edits.tightness == .tight)
    #expect(asked("blur the background a bit").project.finish.portraitBlur == true)
    #expect(asked("don't blur the background") { $0.finish.portraitBlur = true }.project.finish.portraitBlur == nil)
}

/// What is said in the video must never be taken for a setting.
@Test(arguments: ["cut the part about brighter rooms", "Cut the last sentence", "remove the part where it gets darker and colder", "start with the strongest line", "Make it 30 seconds", "remove the music part", "cut the music",
                  "keep only the warm soup", "move the bright idea to the end", "take out every faster", "make it shorter", "remove the music", "put back the zoom call", "add music", "speed up the intro", "make it look like a movie"])
func leavesTheRestToTheModel(_ request: String) {
    let answer = asked(request)
    #expect(answer.project == plain)
    #expect(answer.rest?.lowercased() == request.lowercased())
}

@Test func splitsSettingsFromEdits() {
    let one = asked("cut the last sentence and make it brighter")
    #expect(one.rest == "cut the last sentence" && one.project.finish.brightness > 0)
    let two = asked("Make it 30 seconds and brighter")
    #expect(two.rest == "make it 30 seconds" && two.project.finish.brightness > 0)
    let three = asked("make it brighter and 30 seconds long")
    #expect(three.rest == "make it 30 seconds long" && three.project.finish.brightness > 0)
}

@Test func answersSettingsWithoutTheModel() async throws {
    let brighter = try await Assistant.answer("Make it brighter", for: video())
    #expect(brighter.changes.map(\.title) == ["Brighter"] && brighter.changes.map(\.detail) == ["Brightness 0 to 40"] && brighter.notes.isEmpty)
    #expect((Assistant.apply(brighter.changes, to: video())!.finish.brightness * 500).rounded() == 40)
    var full = video()
    full.finish.brightness = 0.2
    let more = try await Assistant.answer("brighter", for: full)
    #expect(more.changes.isEmpty && more.notes == ["Brightness is already at its highest."])
    let music = try await Assistant.answer("Add music", for: video())
    #expect(music.changes.isEmpty && music.places == [.sound] && music.notes.count == 1)
    let title = try await Assistant.answer("add a title and make it square", for: video())
    #expect(title.places == [.text] && title.changes.map(\.title) == ["Square crop"])
}

@Test func knowsWhereThingsAre() {
    #expect(Place.naming("translate the captions") == .captions)
    #expect(Place.naming("add my logo") == .brand)
    #expect(Place.adding("add a song") == .sound)
    #expect(Place.adding("add back the part about music") == nil)
    #expect(Place.naming("make me look younger") == nil)
}

/// Black has to stay black and white white, or the picture looks as if it stood in fog.
@Test func colorsLeaveBlackAndWhiteAlone() {
    let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])
    func shown(_ gray: Double, _ change: (inout Finish) -> Void) -> [Int] {
        var finish = Finish()
        change(&finish)
        let color = CIColor(red: gray, green: gray, blue: gray, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        let frame = Placing(turn: .identity, size: CGSize(width: 8, height: 8), zoom: 1, focus: CGPoint(x: 0.5, y: 0.5), finish: finish).place(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)))
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(frame, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 4, y: 4, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel.prefix(3).map(Int.init)
    }
    for change in [{ $0.brightness = 0.2 }, { $0.contrast = 1.25 }, { $0.contrast = 0.75 }, { $0.warmth = 1 }, { $0.brightness = -0.2 }] as [(inout Finish) -> Void] { #expect(shown(0, change).allSatisfy { $0 <= 1 }) }
    #expect(shown(1) { $0.brightness = 0.2 }.allSatisfy { $0 >= 254 })
    #expect(shown(1) { $0.contrast = 1.25 }.allSatisfy { $0 >= 254 })
    let plain = shown(0.5) { _ in }[0]
    #expect(shown(0.5) { $0.brightness = 0.08 }[0] > plain + 15)
    #expect(shown(0.5) { $0.brightness = -0.08 }[0] < plain - 15)
    #expect(shown(0.8) { $0.contrast = 1.25 }[0] > shown(0.8) { _ in }[0] && shown(0.2) { $0.contrast = 1.25 }[0] < shown(0.2) { _ in }[0])
    let warm = shown(0.5) { $0.warmth = 0.5 }, cool = shown(0.5) { $0.warmth = -0.5 }
    #expect(warm[0] > warm[2] && cool[2] > cool[0])
}
