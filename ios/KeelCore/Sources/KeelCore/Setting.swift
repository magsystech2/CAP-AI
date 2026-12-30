import Foundation

/// A setting of the whole video that can be asked for in plain words.
public enum Setting: Equatable, Sendable {
    /// Where the dials of "Speed, zoom, color" go, each from -1 to 1.
    case brightness(Double), contrast(Double), color(Double), warmth(Double)
    case colorsAsFilmed
    case speed(Double)
    case zoom(Finish.Zoom), strongZoom, mirror(Bool)
    case shape(Finish.Shape), whole(Bool)
    case grain(Bool), glow(Bool), backgroundAsFilmed
    case captionSize(CaptionLook.Size), captionPlace(CaptionLook.Place), captionColor(CaptionLook.Accent), captionFont(Face), captionStyle(CaptionLook.Style), capitals(Bool)
    /// Times as loud as it is now.
    case music(Double)
    case noMusic

    func apply(to p: inout Project) {
        switch self {
        case .brightness(let dial): p.finish.brightness = dial * 0.2
        case .contrast(let dial): p.finish.contrast = 1 + dial * 0.25
        case .color(let dial): p.finish.saturation = 1 + dial
        case .warmth(let dial): p.finish.warmth = dial
        case .colorsAsFilmed: p.finish.resetColor()
        case .speed(let speed): p.finish.speed = speed
        case .zoom(let zoom): p.finish.zoom = zoom
        case .strongZoom:
            p.finish.strongZoom = true
            if p.finish.zoom == .off { p.finish.zoom = .push }
        case .mirror(let on): p.finish.mirror = on
        case .shape(let shape): p.finish.shape = shape
        case .whole(let whole): p.finish.whole = whole
        case .grain(let on): p.finish.grain = on ? true : nil
        case .glow(let on): p.finish.light = on ? true : nil
        case .backgroundAsFilmed: (p.finish.portraitBlur, p.finish.replaceBackground) = (nil, nil)
        case .captionSize(let size): p.look.size = size; p.look.show()
        case .captionPlace(let place): p.look.place = place; p.look.show()
        // Only Pop colors the word being said.
        case .captionColor(let accent): (p.look.accent, p.look.style) = (accent, .pop)
        case .captionFont(let face): p.look.face = face; p.look.show()
        case .captionStyle(let style): p.look.style = style
        case .capitals(let on): p.look.capitals = on; p.look.show()
        case .music(let times): for at in p.sounds.indices where p.sounds[at].kind == .music { p.sounds[at].volume = Self.louder(p.sounds[at].volume, times) }
        case .noMusic:
            let hadTune = p.sounds.contains(where: \.isTune)
            p.sounds.removeAll { $0.kind == .music }
            if hadTune { p.land(on: nil) }
        }
    }

    private static func louder(_ volume: Double, _ times: Double) -> Double { min(1, max(0, (volume * times * 100).rounded() / 100)) }

    /// What the list of changes says about it, for the project as it is now.
    func words(for p: Project) -> (title: String, detail: String) {
        func dial(_ name: String, _ old: Double, _ new: Double, _ up: String, _ down: String) -> (String, String) {
            func shown(_ value: Double) -> Int { Int((value * 100).rounded()) }
            return (new >= old ? up : down, "\(name) \(shown(old)) to \(shown(new))")
        }
        let f = p.finish
        switch self {
        case .brightness(let new): return dial("Brightness", f.brightness / 0.2, new, "Brighter", "Darker")
        case .contrast(let new): return dial("Contrast", (f.contrast - 1) / 0.25, new, "More contrast", "Less contrast")
        case .color(let new): return dial("Color strength", f.saturation - 1, new, "Stronger colors", new == -1 ? "Black and white" : "Softer colors")
        case .warmth(let new): return dial("Warmth", f.warmth, new, "Warmer colors", "Cooler colors")
        case .colorsAsFilmed: return ("Colors as filmed", "Brightness, contrast, color strength and warmth go back to 0")
        case .speed(let new):
            func shown(_ speed: Double) -> String { speed.formatted(.number.precision(.fractionLength(0...2))) + "×" }
            return (new == 1 ? "Normal speed" : new > f.speed ? "Faster" : "Slower", "Speed \(shown(f.speed)) to \(shown(new))")
        case .zoom(let zoom):
            switch zoom {
            case .off: return ("No zoom", "The picture stays still")
            case .punch: return ("Zoom at cuts", "Jumps closer at cuts")
            case .smooth: return ("Smooth zoom", "Eases closer at cuts")
            case .push: return ("Zoom in", "Moves closer during each shot")
            case .both: return ("Zoom at cuts and in each shot", "Jumps closer at cuts, and moves closer during each shot")
            }
        case .strongZoom: return ("Stronger zoom", "Moves further in")
        case .mirror(let on): return (on ? "Mirror the picture" : "Picture as filmed", on ? "Left and right change places" : "No longer mirrored")
        case .shape(let shape):
            switch shape {
            case .original: return ("Original shape", "As it was filmed")
            case .tall: return ("Vertical crop", "9:16")
            case .portrait: return ("Portrait crop", "4:5")
            case .square: return ("Square crop", "1:1")
            case .wide: return ("Wide crop", "16:9")
            }
        case .whole(let whole): return whole ? ("Show the whole picture", "Bars fill the rest of the shape") : ("Fill the shape", "The edges are cropped, without bars")
        case .grain(let on): return on ? ("Film grain", "Adds the texture of film") : ("No film grain", "The picture is clean again")
        case .glow(let on): return on ? ("Film light", "Adds a warm glow at the edge") : ("No film light", "The glow at the edge goes away")
        case .backgroundAsFilmed: return ("Background as filmed", "No blur and no black")
        case .captionSize(let size): return (size == .small || (size == .medium && p.look.size == .large) ? "Smaller captions" : "Bigger captions", "Caption size \(size.rawValue)")
        case .captionPlace(let place): return ("Captions \(place == .middle ? "in the middle" : "at the \(place.rawValue)")", p.look.style == .off ? "Turns captions on" : "Now \(p.look.place == .middle ? "in the middle" : "at the \(p.look.place.rawValue)")")
        case .captionColor(let accent): return ("\(accent.rawValue.capitalized) captions", "Lights up each word as it is said")
        case .captionFont(let face): return ("Caption font \(face.rawValue.capitalized)", "Now \(p.look.face.rawValue.capitalized)")
        case .captionStyle(let style): return style == .block ? ("Captions in a box", "Easy to read over any picture") : ("Plain captions", "White words, nothing behind them")
        case .capitals(let on): return on ? ("Captions in capitals", "EVERY LETTER IS BIG") : ("Captions in normal letters", "No longer all capitals")
        case .music(let times):
            let old = p.sounds.first { $0.kind == .music }?.volume ?? 0
            return (times >= 1 ? "Louder music" : "Quieter music", "Music volume \(Int((old * 100).rounded()))% to \(Int((Self.louder(old, times) * 100).rounded()))%")
        case .noMusic: return ("Remove the music", "What was filmed keeps its sound")
        }
    }

    /// What to say when the video is that way already.
    func already(in p: Project) -> String {
        func end(_ name: String, _ dial: Double) -> String { abs(dial) == 1 ? "\(name) is already at its \(dial > 0 ? "highest" : "lowest")." : "\(name) is already set to \(Int((dial * 100).rounded()))." }
        switch self {
        case .brightness(let dial): return end("Brightness", dial)
        case .contrast(let dial): return end("Contrast", dial)
        case .color(let dial): return dial == -1 ? "The video is already black and white." : end("Color strength", dial)
        case .warmth(let dial): return end("Warmth", dial)
        case .speed(let speed): return speed == 1 ? "The speed is already normal." : speed == 2 || speed == 0.5 ? "\(speed == 2 ? "2×" : "0.5×") is as \(speed == 2 ? "fast" : "slow") as it gets." : "The speed is already \(speed.formatted())×."
        case .captionSize(let size): return "The captions are already \(size.rawValue)."
        case .music(let times): return times >= 1 ? "The music is already as loud as it gets." : "The music is already silent."
        default: return "“\(words(for: p).title)” is already set."
        }
    }
}

extension CaptionLook {
    /// Someone who asks for bigger captions wants to see them.
    fileprivate mutating func show() { if style == .off { style = .clean } }
}

extension Finish {
    public mutating func resetColor() { (brightness, contrast, saturation, warmth) = (0, 1, 1, 0) }
    public var hasPlainColor: Bool { brightness == 0 && contrast == 1 && saturation == 1 && warmth == 0 }
}

/// Reads settings from the words of a request. It needs no model, so it answers at once and always the same way.
struct WishReader {
    enum Wish: Equatable {
        case set(Setting), look(StudioAction), no(String)
        func apply(to project: inout Project) {
            switch self { case .set(let setting): setting.apply(to: &project); case .look(let look): look.apply(to: &project); case .no: break }
        }
    }

    /// The settings a request names, and the rest of it for the model.
    static func sort(_ request: String, for project: Project) -> (wishes: [Wish], rest: String?) {
        var wishes: [Wish] = [], rest: [String] = [], now = project
        for part in Assistant.parts(of: request) {
            let (found, left) = walk(part, for: now, loosely: false)
            // "Make it 30 seconds and brighter" holds both. Other sentences count whole, or "cut the part where it gets darker and colder" would turn the colors.
            let isMake = part.contains(#/(?i)^\W*(?:(?:please|can you|could you|and|then|also)\s+)*(?:make|turn|set|give|get)\b/#)
            guard left.isEmpty || (isMake && !found.isEmpty) else { rest.append(part); continue }
            wishes += found
            for wish in found { wish.apply(to: &now) }
            if !left.isEmpty {
                let text = left.map { $0.joined(separator: " ") }.joined(separator: " and ")
                rest.append(text.contains(#/\b(?:make|turn|set|give|get)\b/#) ? text : "make it " + text)
            }
        }
        return (wishes, rest.isEmpty ? nil : rest.joined(separator: ", "))
    }

    /// The settings in words the model took for a style. Whatever else they say doesn't matter then.
    static func loosely(_ part: String, for project: Project) -> [Wish]? {
        let found = walk(part, for: project, loosely: true).found
        return found.isEmpty ? nil : found
    }

    /// The wishes in this part of a request, and the clauses that say something else.
    private static func walk(_ part: String, for project: Project, loosely: Bool) -> (found: [Wish], left: [[String]]) {
        var found: [Wish] = [], left: [[String]] = [], now = project, topic: Topic?, stays = false
        let all = clauses(part)
        for words in all {
            var reader = WishReader(words, now, topic: nil)
            var wishes = reader.all()
            // "Make the captions bigger and yellow" goes on about the captions.
            if let topic, reader.topic == nil {
                var again = WishReader(words, now, topic: topic)
                let more = again.all()
                if !more.isEmpty, again.isDone { (reader, wishes) = (again, more) }
            }
            if let new = reader.topic { topic = new }
            guard reader.isDone || (loosely && !reader.saysNo) else { left.append(words); continue }
            for wish in wishes { wish.apply(to: &now) }
            found += wishes
            stays = stays || reader.stays
        }
        // "Make it look like a movie" has only small words, and still asks for something.
        return (found, found.isEmpty && !stays ? all : left)
    }

    private enum Topic { case captions, music }
    private struct Amount { var value: Double; var unit: String }

    private var words: [String]
    private var used: [Bool]
    private let project: Project
    private var topic: Topic?
    private var step = 0.4
    private var amount: Amount?
    /// "To 40" is a place on the dial, "by 40" a way to go.
    private var isPlace = false
    /// "Less bright" and "too bright" both ask for darker.
    private var turns = false
    private var enough = false
    /// Something was named, but not what to do with it.
    private var isStuck = false
    /// "Keep the captions" changes nothing.
    private var stays = false

    private init(_ words: [String], _ project: Project, topic: Topic?) {
        (self.words, self.project, self.topic) = (words, project, topic)
        used = words.map { _ in false }
    }

    /// "Brighter, a bit warmer and with captions" is three wishes.
    private static func clauses(_ text: String) -> [[String]] {
        var text = text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "×", with: "x")
        for whole in ["black and white", "black-and-white", "black & white", "black n white", "b&w", "b/w"] { text = text.replacingOccurrences(of: whole, with: "monochrome") }
        text = text.replacing(#/[\s,]+(?:but\s+)?not\s+(?:too|that|so)\s+much\b/#, with: " a bit")
        let breaks = #/[,;!?\n]+|\.(?=\s|$)|\s+(?:and|but|then|plus|also|with|while)(?=\s)/#
        return text.split(separator: breaks).map { clause in
            clause.split { !($0.isLetter || $0.isNumber || ":.%'+-".contains($0)) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".':")) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
        }.filter { !$0.isEmpty }
    }

    // MARK: Words

    /// Words that carry no wish of their own.
    private static let small: Set<String> = ["make", "makes", "made", "it", "its", "it's", "the", "a", "an", "this", "that", "that's", "these", "those", "them", "they", "my", "our", "your", "video", "videos", "picture", "image", "footage", "film", "movie", "recording",
        "whole", "entire", "please", "can", "could", "would", "will", "you", "i", "i'd", "we", "want", "like", "need", "needs", "to", "be", "is", "are", "look", "looks", "looking", "feel", "feels", "get", "give", "let", "let's", "lets", "set", "turn", "change", "have", "some",
        "of", "for", "me", "in", "on", "at", "by", "so", "just", "now", "then", "also", "and", "as", "overall", "everything", "everywhere", "all", "add", "use", "put", "show", "should", "again", "still", "thanks", "thank", "hey", "ok", "okay", "linecut", "level", "setting", "even", "with", "go", "do", "than", "there", "out"]
    private static let noes: Set<String> = ["no", "not", "don't", "dont", "isn't", "aren't", "never", "without"]

    var isDone: Bool { !isStuck && zip(words, used).allSatisfy { $1 || Self.small.contains($0) } }
    var saysNo: Bool { zip(words, used).contains { !$1 && Self.noes.contains($0) } }

    private func find(_ phrase: String) -> Range<Int>? {
        let wanted = phrase.split(separator: " ").map(String.init)
        guard wanted.count <= words.count else { return nil }
        for start in 0...(words.count - wanted.count) {
            let run = start..<(start + wanted.count)
            if run.allSatisfy({ !used[$0] && words[$0] == wanted[$0 - start] }) { return run }
        }
        return nil
    }
    private func has(_ phrases: String...) -> Bool { phrases.contains { find($0) != nil } }
    /// Whether any of these are said. They count as read then. Longer ones go first in the list.
    private mutating func take(_ phrases: String...) -> Bool { take(phrases) }
    private mutating func take(_ phrases: [String]) -> Bool {
        var any = false
        for phrase in phrases { while let run = find(phrase) { for at in run { used[at] = true }; any = true } }
        return any
    }

    // MARK: What is asked

    private mutating func all() -> [Wish] {
        if topic == nil {
            if take("captions", "caption", "subtitles", "subtitle", "subs") { topic = .captions }
            else if take("background music", "music", "song", "tune", "soundtrack") { topic = .music }
        }
        switch topic {
        case .captions: return captions()
        case .music: return music()
        case nil: break
        }
        if take("background noise", "noise", "hiss", "hum", "room tone") {
            measure()
            isStuck = !take("remove", "reduce", "less", "no", "without", "lower", "clean up", "clean", "get rid of", "cut", "delete", "kill")
            return isStuck ? [] : [.look(.quiet)]
        }
        if take("pauses", "pause", "silences", "silence", "gaps", "gap") { return pauses() }
        if take("background", "backdrop", "behind me", "behind us", "behind them") { measure(); return background() }

        // "9 by 16" is a shape, not an amount.
        var out = shapes()
        measure()
        out += zooms() + film()
        if take("mirrored", "mirror", "flipped", "flip", "horizontally", "unmirror") { out.append(.set(.mirror(!project.finish.mirror))) }
        if take("blurry", "blurred", "blur", "bokeh") { out.append(take("no", "without", "remove", "don't", "less", "off") ? .set(.backgroundAsFilmed) : .look(.blur)) }
        out += speeds() + colors()
        return out
    }

    /// How much, and which way.
    private mutating func measure() {
        let most = take("as possible", "maximum", "max", "completely", "fully")
        for at in words.indices where !used[at] && amount == nil {
            guard let read = words[at].wholeMatch(of: #/([+-]?\d+(?:\.\d+)?)(%|x|percent|times)?/#), let value = Double(read.1) else { continue }
            used[at] = true
            var unit = read.2.map(String.init) ?? ""
            if at + 1 < words.count, ["percent", "times", "x"].contains(words[at + 1]) { unit = words[at + 1]; used[at + 1] = true }
            amount = Amount(value: value, unit: unit == "times" ? "x" : unit == "percent" ? "%" : unit)
            isPlace = at > 0 && ["to", "at"].contains(words[at - 1])
        }
        // "Too much" and "not enough" say which way, so they stay for the names of the dials.
        if !has("too much", "too little") {
            let a = take("a little bit", "a bit", "a little", "a touch", "a tad", "little", "bit", "slightly", "slight", "somewhat")
            let b = take("a lot", "lots", "lot", "much", "way", "far", "very", "really", "super", "extremely")
            step = most ? 2 : a ? 0.2 : b ? 0.8 : 0.4
        } else if most { step = 2 }
        if has("not"), has("enough") { enough = take("not", "enough") }
        if !enough, has("less", "too", "not"), !has("too much", "too little") { turns = true }
    }

    /// Up is true, down is false, for a dial called by its name.
    private mutating func way() -> Bool? {
        if take("too much") { return false }
        if take("too little") || enough { return true }
        if take("more", "up", "increase", "raise", "boost", "higher", "stronger", "richer", "enhance") { return true }
        if take("less", "down", "reduce", "decrease", "lower", "drop", "weaker", "softer") { return false }
        return nil
    }

    /// Whether a word like "brighter" asks for up, once "less" and "too" are read.
    private mutating func turned(_ up: Bool) -> Bool {
        _ = take("less", "too", "more", "not")
        return turns ? !up : up
    }

    private func dial(_ now: Double, up: Bool) -> Double {
        var share = step
        if let amount, amount.unit != "x" {
            if isPlace { return min(1, max(-1, (amount.value / 100))) }
            share = abs(amount.value) / 100
        }
        return min(1, max(-1, ((now + (up ? share : -share)) * 100).rounded() / 100))
    }

    /// A dial called by its name: "more contrast", "contrast 40", "normal contrast".
    private mutating func named(_ now: Double) -> Double? {
        if take("normal", "original", "default", "reset", "natural") { return 0 }
        if let up = way() { return dial(now, up: up) }
        if let amount, amount.unit != "x" { return min(1, max(-1, amount.value / 100)) }
        return nil
    }

    private mutating func colors() -> [Wish] {
        let f = project.finish
        var out: [Wish] = []
        let light = f.brightness / 0.2, punch = (f.contrast - 1) / 0.25, strength = f.saturation - 1
        if take("monochrome", "grayscale", "greyscale", "colorless", "colourless") { _ = take("in", "colors", "color"); return take("no", "not", "without", "don't") ? [.set(.colorsAsFilmed)] : [.set(.color(-1))] }
        if take("filters", "filter"), take("no", "without", "remove", "off", "reset") { return [.set(.colorsAsFilmed)] }
        if take("brightness", "exposure"), let dial = named(light) { out.append(.set(.brightness(dial))) }
        if take("contrast"), let dial = named(punch) { out.append(.set(.contrast(dial))) }
        if take("saturation"), let dial = named(strength) { out.append(.set(.color(dial))) }
        if take("warmth"), let dial = named(f.warmth) { out.append(.set(.warmth(dial))) }

        if take("warmer", "warm", "cozier", "cosier", "cozy", "cosy", "golden") { _ = take("tones", "tone", "colors", "color", "colours", "colour"); out.append(.set(.warmth(dial(f.warmth, up: turned(true))))) }
        else if take("cooler", "colder", "cold", "bluer", "icy") || (has("cool") && has("tones", "tone", "colors", "color", "colours", "colour") && take("cool")) { _ = take("tones", "tone", "colors", "color", "colours", "colour"); out.append(.set(.warmth(dial(f.warmth, up: turned(false))))) }
        else if has("too"), take("yellow", "orange") { out.append(.set(.warmth(dial(f.warmth, up: false)))); _ = take("too") }
        else if has("too"), take("blue") { out.append(.set(.warmth(dial(f.warmth, up: true)))); _ = take("too") }

        if take("colorful", "colourful", "vivid", "vibrant", "saturated", "livelier", "lively") { _ = take("colors", "color", "colours", "colour"); out.append(.set(.color(dial(strength, up: turned(true))))) }
        else if take("muted", "faded", "pastel", "desaturated", "desaturate", "paler", "pale") { _ = take("colors", "color", "colours", "colour"); out.append(.set(.color(dial(strength, up: turned(false))))) }
        else if take("colors", "color", "colours", "colour") {
            if take("normal", "original", "natural", "real", "reset", "default", "as filmed") { return [.set(.colorsAsFilmed)] }
            if take("no", "without", "remove", "off", "take away") { return [.set(.color(-1))] }
            if take("brighter", "brighten", "bright", "bolder", "bold", "pop") { out.append(.set(.color(dial(strength, up: turned(true))))) }
            else if let up = way() { out.append(.set(.color(dial(strength, up: up)))) }
            else if let amount, amount.unit != "x" { out.append(.set(.color(min(1, max(-1, amount.value / 100))))) }
        }

        if take("contrasty", "punchier", "punchy", "crisper", "crisp") { out.append(.set(.contrast(dial(punch, up: turned(true))))) }
        else if take("flatter", "flat", "washed out") { out.append(.set(.contrast(dial(punch, up: turned(false))))) }

        if take("brighter", "brighten", "bright", "lighter", "lighten") { _ = take("up"); out.append(.set(.brightness(dial(light, up: turned(true))))) }
        else if take("darker", "darken", "dark", "dimmer", "dim") { _ = take("down"); out.append(.set(.brightness(dial(light, up: turned(false))))) }
        else if take("light"), let up = way() { out.append(.set(.brightness(dial(light, up: up)))) }
        return out
    }

    private mutating func speeds() -> [Wish] {
        let now = project.finish.speed
        func held(_ speed: Double) -> Wish { .set(.speed(min(2, max(0.5, (speed * 20).rounded() / 20)))) }
        if take("faster pace", "faster paced", "fast paced", "quicker pace", "faster cuts", "snappier", "snappy") { return [.look(.tight)] }
        if take("slower pace", "calmer pace", "slower cuts") { return [.look(.loose)] }
        if take("slow motion", "slow-motion", "slow-mo", "slowmo", "slow mo", "half speed", "half as fast", "half the speed") { return [held(0.5)] }
        if take("double speed", "twice as fast", "double the speed", "twice the speed") { return [held(2)] }
        let noun = take("speed", "tempo")
        if noun, take("normal", "original", "regular", "real", "reset", "default") { return [held(1)] }
        let more = amount?.unit == "%" ? (amount?.value ?? 0) / 100 : step == 0.2 ? 0.1 : step >= 0.8 ? 0.5 : 0.25
        var up: Bool?
        if take("faster", "quicker", "fast", "quick") { up = turned(true) }
        else if take("slower", "slow") { _ = take("down"); up = turned(false) }
        else if noun { up = way() }
        if let amount, amount.unit == "x" || (noun && amount.unit != "%" && amount.value <= 3) { return [held(up == false && amount.value > 1 ? now / amount.value : amount.value)] }
        if noun, isPlace || up == nil, let amount, amount.unit == "%" { return [held(amount.value / 100)] }
        return up.map { [held($0 ? now * (1 + more) : now * (1 - more * (amount == nil ? 0.8 : 1)))] } ?? []
    }

    private mutating func shapes() -> [Wish] {
        var out: [Wish] = [], shape = project.finish.shape
        // Without bars comes first, or "no bars" would ask for bars.
        let fills = take("without black bars", "without bars", "no black bars", "no bars", "remove the black bars", "remove black bars", "remove the bars", "remove bars", "fill the screen", "fill the frame", "fill the shape", "full screen", "fullscreen", "fill")
        let fits = take("don't crop", "no crop", "no cropping", "without cropping", "uncropped", "black bars", "bars", "letterbox")
            || (has("show", "see", "fit", "keep") && take("whole picture", "full picture", "entire picture", "whole frame", "full frame", "whole image"))
        if fits { _ = take("see", "fit", "keep") }
        if take("original shape", "original size", "original format", "original ratio", "original aspect ratio", "original crop", "normal shape") { shape = .original; out = [.set(.shape(.original))] }
        else if take("vertically", "vertical", "tall", "9:16", "9x16", "9 by 16", "portrait") { shape = .tall; out = [.look(.tall)] }
        else if take("square", "1:1", "1x1") { shape = .square; out = [.look(.square)] }
        else if take("widescreen", "wide", "horizontal", "landscape", "16:9", "16x9", "16 by 9") { shape = .wide; out = [.set(.shape(.wide))] }
        else if take("4:5", "4x5", "4 by 5") { shape = .portrait; out = [.set(.shape(.portrait))] }
        if !out.isEmpty { _ = take("aspect ratio", "ratio", "shape", "format", "cropped", "crop", "mode", "size", "screen", "frame", "aspect") }
        if fills { out.append(.set(.whole(false))) }
        else if fits { out.append(shape == .original ? .no("The whole picture already shows. Bars only come with another shape, like vertical.") : .set(.whole(true))) }
        return out
    }

    private mutating func zooms() -> [Wish] {
        if take("push in") { return [.set(.zoom(.push))] }
        if take("punch in", "punch ins") { return [.set(.zoom(.punch))] }
        guard take("zooming", "zooms", "zoom") else { return [] }
        // "2x zoom" says nothing about the speed.
        amount = nil
        _ = take("face", "faces")
        if take("no", "without", "remove", "off", "stop", "don't", "out", "less") { return [.set(.zoom(.off))] }
        if take("cuts", "cut", "punch") { _ = take("in"); return [.set(.zoom(.punch))] }
        if take("smooth", "smoothly") { _ = take("in"); return [.set(.zoom(.smooth))] }
        if take("stronger", "more", "closer") || step >= 0.8 { _ = take("in"); return [.set(.strongZoom)] }
        _ = take("slowly", "slow", "in", "push")
        return [.set(.zoom(.push))]
    }

    private mutating func film() -> [Wish] {
        func off(_ me: inout WishReader) -> Bool { me.take("no", "without", "remove", "off", "less", "don't") }
        if take("light leaks", "light leak", "film light", "warm light", "warm glow", "glow") { return [.set(.glow(!off(&self)))] }
        if take("film grain", "grainy", "grain", "film look", "old film", "vintage", "retro") { return [.set(.grain(!off(&self)))] }
        return []
    }

    private mutating func pauses() -> [Wish] {
        let long = take("longer", "more", "looser", "loosen", "slower", "leave", "keep"), tooLong = take("too long"), tooShort = take("too short")
        if tooLong { return [.look(.tight)] }
        if long || tooShort { return [.look(.loose)] }
        isStuck = !take("shorter", "shorten", "tighter", "tighten", "less", "fewer", "remove", "cut", "trim", "no", "without", "faster", "reduce", "delete", "smaller", "quicker")
        return isStuck ? [] : [.look(.tight)]
    }

    private mutating func background() -> [Wish] {
        if take("unblurred", "unblur", "remove the blur") { return [.set(.backgroundAsFilmed)] }
        let no = take("no", "without", "don't", "less")
        if take("blurry", "blurred", "blur", "soften", "softer", "soft", "bokeh", "out of focus") { return [no ? .set(.backgroundAsFilmed) : .look(.blur)] }
        if no || take("remove", "hide", "delete", "black", "darker", "darken", "dark", "get rid of", "replace") { _ = take("black"); return [.look(.black)] }
        if take("normal", "original", "real", "back", "sharp", "as filmed", "bring") { _ = take("bring", "back"); return [.set(.backgroundAsFilmed)] }
        isStuck = true
        return []
    }

    private mutating func captions() -> [Wish] {
        let look = project.look
        var out: [Wish] = []
        stays = take("keep", "leave")
        if stays { return [] }
        if take("not in capitals", "no capitals", "no caps", "lowercase", "lower case", "small letters", "normal letters") { out.append(.set(.capitals(false))) }
        else if take("all caps", "all capitals", "capital letters", "capitals", "capital", "uppercase", "upper case", "caps") { out.append(.set(.capitals(true))) }
        let small = take("too small"), big = take("too big", "too large")
        let bigger = take("bigger", "larger", "big", "large", "huge") || small, smaller = take("smaller", "small", "tiny") || big
        _ = take("a bit", "a little", "much", "a lot", "slightly", "bit", "little")
        if bigger != smaller { out.append(.set(.captionSize(bigger ? (look.size == .small ? .medium : .large) : look.size == .large ? .medium : .small))) }
        if take("on top", "top", "higher", "up", "above") { out.append(.set(.captionPlace(.top))) }
        else if take("middle", "center", "centre") { out.append(.set(.captionPlace(.middle))) }
        else if take("bottom", "lower", "down", "below") { out.append(.set(.captionPlace(.bottom))) }
        if !out.isEmpty { _ = take("move") }
        for (names, accent) in [(["yellow", "gold", "golden"], CaptionLook.Accent.gold), (["green"], .green), (["pink"], .pink), (["blue"], .blue)] where take(names) { out.append(.set(.captionColor(accent))) }
        for (names, face) in [(["rounded", "round"], Face.rounded), (["serif"], .serif), (["poster", "bolder", "bold", "thicker", "thick"], .poster), (["typewriter", "typed"], .typed), (["handwritten", "handwriting", "script", "cursive"], .script)] where take(names) { out.append(.set(.captionFont(face))) }
        if take("without a box", "without box", "no box", "remove the box", "plain", "clean", "simple", "white") { out.append(.set(.captionStyle(.clean))) }
        else if take("boxed", "box", "block") { out.append(.set(.captionStyle(.block))) }
        if take("red", "orange", "purple", "black") { out.append(.no("Captions come in white, or with the spoken word in gold, green, pink or blue.")) }
        if take("animated", "animate", "bouncy", "bouncing", "bounce", "moving") { out.append(.look(.animated)) }
        if !out.isEmpty { _ = take("font", "letters", "color", "colour", "style", "words", "highlight", "highlighted"); return out }
        if take("get rid of", "no", "without", "remove", "hide", "delete", "off", "disable", "stop", "don't") { return [.look(.noCaptions)] }
        _ = take("highlighted", "highlight", "highlights", "karaoke", "word by word", "words", "spoken", "enable", "include")
        return [.look(.captions)]
    }

    private mutating func music() -> [Wish] {
        _ = take("volume")
        let under = take("under speech", "during speech", "under my voice", "under my speech", "behind my voice", "when i talk", "when i speak", "when i'm talking", "while i talk", "while i speak", "while i'm talking", "when talking", "while talking")
        if under { _ = take("lower", "quieter", "down", "duck", "reduce", "less", "softer"); return [.look(.duck)] }
        stays = take("keep", "leave")
        if stays { return [] }
        measure()
        let old = project.sounds.first { $0.kind == .music }?.volume
        var up: Bool?
        if take("louder", "loud") { up = turned(true) } else if take("quieter", "quiet", "softer", "soft", "calmer") { up = turned(false) }
        else if take("get rid of", "no", "without", "remove", "delete", "mute", "off", "stop", "take out", "silence") {
            // Without a tune, "remove the music" can only mean what is said about it.
            isStuck = old == nil
            return isStuck ? [] : [.set(.noMusic)]
        } else {
            up = way()
            if up == nil, amount == nil { isStuck = true; return [] }
        }
        guard let old else { return [.no("There’s no music in this video yet.")] }
        guard let up else {
            return [.set(.music(min(100, max(0, amount?.value ?? 100)) / 100 / max(old, 0.01)))]
        }
        if let amount { return [.set(.music(up ? 1 + amount.value / 100 : max(0, 1 - amount.value / 100)))] }
        return [.set(.music(up ? (step == 0.2 ? 1.25 : step >= 0.8 ? 2.5 : 1.6) : (step == 0.2 ? 0.8 : step >= 0.8 ? 0.3 : 0.6)))]
    }
}

/// A page of the editor that may do what can't be asked for here.
public enum Place: String, CaseIterable, Sendable {
    case brand, sound, text, scenes, captions, layouts, look

    private var cues: Set<String> {
        switch self {
        case .brand: ["logo", "watermark", "brand", "branding"]
        case .sound: ["music", "song", "tune", "soundtrack", "sound", "sounds", "audio", "voiceover", "voice-over", "narration", "volume", "louder", "quieter", "mute", "unmute"]
        case .text: ["text", "title", "titles", "sticker", "stickers", "emoji", "emojis", "arrow"]
        case .scenes: ["photo", "photos", "clip", "clips", "scene", "scenes", "b-roll", "broll", "transition", "transitions"]
        case .captions: ["caption", "captions", "subtitle", "subtitles", "font"]
        case .layouts: ["layout", "layouts", "shape", "crop", "rotate"]
        case .look: ["filter", "filters", "effect", "effects", "color", "colors", "colour", "colours", "zoom", "speed", "background", "cinematic", "brightness", "contrast"]
        }
    }
    static func naming(_ wish: String) -> Place? {
        let words = Set(wish.lowercased().split { !$0.isLetter && $0 != "-" }.map(String.init))
        return allCases.first { !$0.cues.isDisjoint(with: words) }
    }
    /// "Add a song" needs no model to know where it belongs. "Add back the part about music" does.
    static func adding(_ part: String) -> Place? {
        guard part.contains(#/(?i)^\W*(?:(?:please|can you|could you|and|then|also)\s+)*(?:add|insert|record|include)\b/#), !part.contains(#/(?i)\b(?:back|part|about|story|sentence|line|where|when)\b/#) else { return nil }
        return naming(part)
    }
}
