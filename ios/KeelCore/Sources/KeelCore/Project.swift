import Foundation

public struct Overlay: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, sticker, photo }
    public var id = UUID()
    public var kind: Kind
    public var text = ""
    public var file: String?
    /// The middle, from the top left, as a share of the picture.
    public var x = 0.5
    public var y = 0.2
    /// Share of the picture's short side.
    public var size: Double
    /// The source moment it appears at, so it stays with the words when the cut changes.
    public var start: Double
    public var length = 3.0
    public var face = Face.clean
    public var color = Tint.white
    public var back = Back.shadow
    public var motion = Motion.none
    /// A template's words stay for one clip, or for the whole video, whatever happens to the cut. Setting a time by hand ends that.
    public enum Hold: String, Codable, Sendable { case clip, all }
    public var hold: Hold?
    /// With one clip: how long into it the words come.
    public var delay: Double?
    /// Where a template's words stand in a tall video, kept while another shape has them elsewhere.
    var home: Double?

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        kind = try box.decode(Kind.self, forKey: .kind)
        text = try box.decodeIfPresent(String.self, forKey: .text) ?? ""
        file = try box.decodeIfPresent(String.self, forKey: .file)
        x = try box.decode(Double.self, forKey: .x)
        y = try box.decode(Double.self, forKey: .y)
        size = try box.decode(Double.self, forKey: .size)
        start = try box.decode(Double.self, forKey: .start)
        length = try box.decode(Double.self, forKey: .length)
        face = try box.decodeIfPresent(Face.self, forKey: .face) ?? .clean
        color = try box.decodeIfPresent(Tint.self, forKey: .color) ?? .white
        back = try box.decodeIfPresent(Back.self, forKey: .back) ?? .shadow
        motion = try box.decodeIfPresent(Motion.self, forKey: .motion) ?? .none
        hold = try? box.decodeIfPresent(Hold.self, forKey: .hold)
        delay = try box.decodeIfPresent(Double.self, forKey: .delay)
        home = try box.decodeIfPresent(Double.self, forKey: .home)
    }

    public init(kind: Kind, text: String = "", file: String? = nil, size: Double, start: Double) {
        self.kind = kind; self.text = text; self.file = file; self.size = size; self.start = start
    }
}

public enum Face: String, Codable, CaseIterable, Identifiable, Sendable {
    case clean, rounded, serif, poster, typed, script
    public var id: Self { self }
}

public enum Tint: String, Codable, CaseIterable, Identifiable, Sendable {
    case white, black, yellow, red, green, blue, pink
    public var id: Self { self }
    public var rgb: (Double, Double, Double) {
        switch self {
        case .white: (1, 1, 1); case .black: (0.07, 0.07, 0.07); case .yellow: (1, 0.84, 0.2); case .red: (1, 0.27, 0.23)
        case .green: (0.35, 0.9, 0.45); case .blue: (0.35, 0.68, 1); case .pink: (1, 0.5, 0.75)
        }
    }
}

public enum Back: String, Codable, CaseIterable, Identifiable, Sendable {
    case shadow, outline, dark, light, plain
    /// Huge letters with the video showing through them, and black around them.
    case photo
    public var id: Self { self }
}

public enum Motion: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, fade, pop, rise
    /// One word after another.
    case words
    public var id: Self { self }

    /// How long something that shows for this long takes to come in, and to go.
    static func quick(_ length: Double) -> Double { min(0.3, length / 3) }
    /// The seconds until it has come in and settled.
    public func arrival(_ length: Double) -> Double { self == .none ? 0 : Self.quick(length) + 0.12 }
}

extension Span {
    /// The part to play to see something come in that shows for this long: until a moment after it has settled, and before it goes again.
    public func entrance(_ arrival: Double) -> Span {
        Span(start, start + max(arrival, min(arrival + 0.4, length - Motion.quick(length) - 0.05)))
    }
}

extension Overlay {
    /// Words that come one after another share the first part of the time, so there is time left to read them all.
    func pace(_ length: Double) -> (count: Int, each: Double) {
        let count = text.split(whereSeparator: \.isWhitespace).count
        return (count, min(0.35, length * 0.55 / Double(max(1, count))))
    }

    /// The seconds until all of it is there, when it shows for this long. Letters filled with the video only know words.
    public func arrival(_ length: Double) -> Double {
        guard kind == .text else { return motion.arrival(length) }
        if motion == .words { let (count, each) = pace(length); return Double(count) * each }
        return back == .photo ? 0 : motion.arrival(length)
    }
}

public struct Sound: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case music, voice, effect }
    public var id = UUID()
    public var kind: Kind
    public var title: String
    public var file: String
    public var volume: Double
    /// Music covers the whole cut. Voiceovers and effects start at this source moment.
    public var start = 0.0
    public init(kind: Kind, title: String, file: String, volume: Double, start: Double = 0) {
        self.kind = kind; self.title = title; self.file = file; self.volume = volume; self.start = start
    }
    /// The files of the app's own tunes start with this.
    public static let tunePrefix = "tune-"
    public var isTune: Bool { kind == .music && file.hasPrefix(Self.tunePrefix) }
}

public extension Project {
    /// One of the app's own tunes plays at a time. A new one takes the place and the volume of the last. Nil takes it off.
    mutating func setTune(_ tune: Sound?) {
        guard var tune else { sounds.removeAll(where: \.isTune); return }
        guard let old = sounds.firstIndex(where: \.isTune) else { sounds.append(tune); return }
        tune.volume = sounds[old].volume
        sounds[old] = tune
    }
}

public struct Finish: Codable, Equatable, Sendable {
    public enum Zoom: String, Codable, CaseIterable, Identifiable, Sendable {
        case off, punch, smooth, push, both
        public var id: Self { self }
    }
    public enum Shape: String, Codable, CaseIterable, Identifiable, Sendable {
        case original = "Original", tall = "9:16", portrait = "4:5", square = "1:1", wide = "16:9"
        public var id: Self { self }
        var ratio: Double? { switch self { case .original: nil; case .tall: 9 / 16; case .portrait: 4 / 5; case .square: 1; case .wide: 16 / 9 } }
    }
    public var replaceBackground: Bool? = nil
    public var quietPauses: Bool? = nil
    public var portraitBlur: Bool? = nil
    public var duckMusic: Bool? = nil
    /// Film grain, and a warm light at the edge.
    public var grain: Bool? = nil
    public var light: Bool? = nil
    public var zoom = Zoom.off
    public var strongZoom = false
    public var shape = Shape.original
    /// Fits the whole picture inside the shape, with bars, in place of filling it.
    public var whole = false
    public var mirror = false
    public var speed = 1.0
    public var brightness = 0.0
    public var contrast = 1.0
    public var saturation = 1.0
    /// From -1, cooler, to 1, warmer.
    public var warmth = 0.0
    public init() {}

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        // Version 0.2 had one zoom, named by its strength.
        replaceBackground = try box.decodeIfPresent(Bool.self, forKey: .replaceBackground)
        quietPauses = try box.decodeIfPresent(Bool.self, forKey: .quietPauses)
        portraitBlur = try box.decodeIfPresent(Bool.self, forKey: .portraitBlur)
        duckMusic = try box.decodeIfPresent(Bool.self, forKey: .duckMusic)
        grain = try box.decodeIfPresent(Bool.self, forKey: .grain)
        light = try box.decodeIfPresent(Bool.self, forKey: .light)
        let zoom = try box.decodeIfPresent(String.self, forKey: .zoom) ?? "off"
        self.zoom = Zoom(rawValue: zoom) ?? (zoom == "gentle" || zoom == "strong" ? .punch : .off)
        strongZoom = try box.decodeIfPresent(Bool.self, forKey: .strongZoom) ?? (zoom == "strong")
        shape = try box.decodeIfPresent(Shape.self, forKey: .shape) ?? .original
        whole = try box.decodeIfPresent(Bool.self, forKey: .whole) ?? false
        mirror = try box.decodeIfPresent(Bool.self, forKey: .mirror) ?? false
        speed = try box.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        brightness = try box.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try box.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        saturation = try box.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        warmth = try box.decodeIfPresent(Double.self, forKey: .warmth) ?? 0
    }

    /// How far in the picture is, `at` seconds into a shot. `near` shots are the closer half of a punch.
    func scale(near: Bool, wasNear: Bool, at: Double, length: Double) -> Double {
        let amount = strongZoom ? 0.22 : 0.1
        let ease = { (share: Double) in let x = min(1, max(0, share)); return x * x * (3 - 2 * x) }
        switch zoom {
        case .off: return 1
        case .punch: return near ? 1 + amount : 1
        case .smooth:
            let from = wasNear ? amount : 0, to = near ? amount : 0
            return 1 + from + (to - from) * ease(at / 0.45)
        case .push: return 1 + amount * min(1, max(0, at / max(length, 2.5)))
        case .both: return (near ? 1 + amount : 1) * (1 + amount * 0.6 * min(1, max(0, at / max(length, 2.5))))
        }
    }
}

public struct Project: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var title: String
    public var created = Date.now
    public var clips: [Clip]
    public var take: Take
    public var edits = Edits()
    public var look = CaptionLook()
    public var videoLayers: [InsetVideo] = []
    public var cutaway: Cutaway? = nil
    public var overlays: [Overlay] = []
    public var sounds: [Sound] = []
    public var finish = Finish() { didSet { if oldValue.shape != finish.shape { placeTemplateWords(from: oldValue.shape) } } }
    /// What the take has to say, one line per point.
    public var brief = ""
    /// Lines the person has said are right, though a sentence says them in other words.
    public var briefAgreed: Set<String>?
    /// False when speech could not be read, so only pauses are marked.
    public var hasTranscript: Bool
    /// Plain imports use one editable shot per clip until speech is requested.
    public var deferredSpeech: Bool?
    /// False on phones whose speech model leaves out "um" and "uh".
    public var hearsFillers: Bool
    /// When this version was last saved to Photos.
    public var exported: Date?
    public var cover: Cover?
    /// The template this was made with. It draws the clips.
    public var template: Template?
    /// The beat of the tune a photo set keeps to.
    public var beat: Beat?
    /// Plays the clips without their own sound.
    public var mutesClips: Bool?
    /// Nil for projects made before automatic cuts had to be looked at.
    public var review: SeenCuts?

    public init(title: String, clip: Clip, take: Take, hasTranscript: Bool, hearsFillers: Bool) {
        self.title = title; clips = [clip]; self.take = take; self.hasTranscript = hasTranscript; self.hearsFillers = hearsFillers
    }

    private enum OldKeys: String, CodingKey { case file, info }
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        title = try box.decode(String.self, forKey: .title)
        created = try box.decode(Date.self, forKey: .created)
        take = try box.decode(Take.self, forKey: .take)
        if let clips = try box.decodeIfPresent([Clip].self, forKey: .clips) { self.clips = clips } else {
            // Version 0.1 held a single video.
            let old = try decoder.container(keyedBy: OldKeys.self)
            clips = [Clip(file: try old.decode(String.self, forKey: .file), info: try old.decode(SourceInfo.self, forKey: .info))]
        }
        edits = try box.decodeIfPresent(Edits.self, forKey: .edits) ?? Edits()
        look = try box.decodeIfPresent(CaptionLook.self, forKey: .look) ?? CaptionLook()
        videoLayers = try box.decodeIfPresent([InsetVideo].self, forKey: .videoLayers) ?? []
        cutaway = try box.decodeIfPresent(Cutaway.self, forKey: .cutaway)
        overlays = try box.decodeIfPresent([Overlay].self, forKey: .overlays) ?? []
        sounds = try box.decodeIfPresent([Sound].self, forKey: .sounds) ?? []
        finish = try box.decodeIfPresent(Finish.self, forKey: .finish) ?? Finish()
        brief = try box.decodeIfPresent(String.self, forKey: .brief) ?? ""
        briefAgreed = try box.decodeIfPresent(Set<String>.self, forKey: .briefAgreed)
        deferredSpeech = try box.decodeIfPresent(Bool.self, forKey: .deferredSpeech)
        hasTranscript = try box.decodeIfPresent(Bool.self, forKey: .hasTranscript) ?? take.hasWords
        hearsFillers = try box.decodeIfPresent(Bool.self, forKey: .hearsFillers) ?? true
        exported = try box.decodeIfPresent(Date.self, forKey: .exported)
        cover = try box.decodeIfPresent(Cover.self, forKey: .cover)
        template = try? box.decodeIfPresent(Template.self, forKey: .template)
        beat = try? box.decodeIfPresent(Beat.self, forKey: .beat)
        mutesClips = try box.decodeIfPresent(Bool.self, forKey: .mutesClips)
        review = try box.decodeIfPresent(SeenCuts.self, forKey: .review)
    }

    public var plan: CutPlan { take.plan(edits, clips: clips, speed: finish.speed) }
    public var original: CutPlan { CutPlan(pieces: clips.enumerated().map { Piece(clip: $0, span: Span($1.start, $1.end)) }) }
    public var scenes: [Scene] { take.scenes(edits, clips: clips) }

    /// Every name a video gets before anyone has read its words starts like this.
    public static let plainName = "Take, "

    /// Where each piece keeps its crop. It only moves for a face that sits somewhere else, never for a small shift,
    /// and a piece without a face stays where the one before it was.
    public func aims(_ pieces: [Piece]) -> [CGPoint] {
        var last: [Int: CGPoint] = [:]
        return pieces.map { piece in
            guard clips.indices.contains(piece.clip) else { return CGPoint(x: 0.5, y: 0.4) }
            let now = last[piece.clip] ?? clips[piece.clip].focus
            let seen = clips[piece.clip].focus(in: piece.span) ?? now
            let aim = max(abs(seen.x - now.x), abs(seen.y - now.y)) > 0.08 ? seen : now
            last[piece.clip] = aim
            return aim
        }
    }

    /// The first words that play, as a name.
    public var openingWords: String? {
        let kept = take.kept(edits)
        let words = take.words.indices.filter { kept[$0] && take.words[$0].kind == .word }.prefix(6).map { edits.text(take.words[$0]) }
        guard words.count >= 2 else { return nil }
        return words.joined(separator: " ").trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ",.!?")))
    }

    /// Rewrites one caption. Words map one to one; extra words join the last, and missing ones go blank. The cut stays the same.
    public mutating func rewrite(_ ids: [Int], as line: String) {
        let new = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !ids.isEmpty, !new.isEmpty else { return }
        for (index, id) in ids.enumerated() {
            guard let word = take.words.first(where: { $0.id == id }) else { continue }
            let text = index == ids.count - 1 ? new.dropFirst(index).joined(separator: " ") : index < new.count ? new[index] : ""
            edits.fixed[id] = text == word.text ? nil : text
        }
    }

    public mutating func add(_ clip: Clip, _ other: Take) {
        let start = clips.last?.end ?? 0
        // The next clip begins exactly where the last one ends, whatever rounding the audio length had.
        take.duration = start
        let count = take.words.count
        take.append(other)
        var clip = clip
        clip.start = start
        clips.append(clip)
        if edits.scenes != nil {
            let added = Set(take.words[count...].map(\.id))
            edits.scenes! += take.filmedScenes(clips: clips).filter { added.contains($0.first) }
        }
    }

    /// Whether another clip still fits in the longest project LineCut makes.
    public func hasRoom(for info: SourceInfo) -> Bool { (clips.last?.end ?? 0) + info.duration <= Media.limit }

    /// True when the person has cut, fixed or moved something by hand.
    public var hasOwnCuts: Bool {
        var untouched = Edits()
        untouched.tightness = edits.tightness
        if deferredSpeech == true {
            for word in take.words { untouched.keep[word.id] = true }
        }
        return edits != untouched
    }

    /// Puts in newly read words and keeps everything else. The cuts belong to the old words, so they start over,
    /// unless the video was never read: those cuts were made by eye and stay where they are.
    /// False, with nothing changed, when the clips are no longer the ones that were read.
    public mutating func use(_ reads: [(clip: Clip, take: Take, heard: Bool?)]) -> Bool {
        guard let first = reads.first, reads.map(\.clip.file) == clips.map(\.file) else { return false }
        var fresh = Project(title: title, clip: first.clip, take: first.take, hasTranscript: first.heard != nil, hearsFillers: first.heard ?? false)
        for read in reads.dropFirst() { fresh.add(read.clip, read.take, heard: read.heard) }
        fresh.edits.tightness = edits.tightness
        if deferredSpeech == true { fresh.carryCuts(from: self) }
        (clips, take, hasTranscript, hearsFillers) = (fresh.clips, fresh.take, fresh.hasTranscript, fresh.hearsFillers)
        (edits, deferredSpeech) = (fresh.edits, nil)
        // The numbers belong to other words now.
        review = SeenCuts()
        if title.hasPrefix(Self.plainName), let name = openingWords { title = name }
        return true
    }

    /// Repeats cuts made before the words were known. Every edge lands on the same moment, and nothing else is cut.
    private mutating func carryCuts(from old: Project) {
        let parts = old.take.words, kept = Dictionary(uniqueKeysWithValues: zip(parts.map(\.id), old.take.kept(old.edits)))
        // An edge can fall inside a word. The larger side keeps the text, and the other counts as sound.
        for edge in parts.dropFirst().map(\.start) {
            guard let index = take.words.firstIndex(where: { edge - $0.start > 0.02 && $0.end - edge > 0.02 }) else { continue }
            var head = take.words[index], tail = head
            (head.end, tail.start) = (edge, edge)
            if head.kind == .word {
                if head.length >= tail.length { (tail.kind, tail.text, tail.auto) = (.sound, "", nil) }
                else { (head.kind, head.text, head.auto) = (.sound, "", nil) }
            }
            take.words.replaceSubrange(index...index, with: [head, tail])
        }
        for index in take.words.indices { take.words[index].id = index }
        guard old.hasOwnCuts else { keepEverything(); return }

        func inside(_ part: Word) -> [Word] {
            take.words.filter { let middle = ($0.start + $0.end) / 2; return middle >= part.start && middle < part.end }
        }
        for part in parts {
            for word in inside(part) {
                if kept[part.id] != true { edits.keep[word.id] = false }
                else if word.kind == .pause || word.auto != nil { edits.keep[word.id] = true }
                if old.edits.locked.contains(part.id) { edits.locked.insert(word.id) }
            }
        }
        edits.scenes = scenes(like: old, inside: inside)
    }

    /// The old scenes over the new words. Long talk still reads as separate lines, so a scene is parted where a new one would
    /// have begun, at the words that `mayPart` allows.
    private func scenes(like old: Project, inside: (Word) -> [Word], mayPart: (Word) -> Bool = { _ in true }) -> [Scene] {
        let filmed = Set(take.filmedScenes(clips: clips).map(\.first))
        var list: [Scene] = []
        for scene in old.scenes {
            let ids = old.take.words(in: scene).flatMap(inside).map(\.id)
            guard let first = ids.min(), let last = ids.max() else { continue }
            var whole = Scene(first, last)
            (whole.trimStart, whole.trimEnd) = (scene.trimStart, scene.trimEnd)
            guard scene.trimStart == 0, scene.trimEnd == 0 else { list.append(whole); continue }
            // A sliver never stands alone, because the cut would drop it.
            var starts = [first]
            for id in (first...last).dropFirst() where filmed.contains(id) && mayPart(take.words[id]) {
                let at = take.words[id].start
                if at - take.words[starts[starts.count - 1]].start >= 0.1, take.words[last].end - at >= 0.1 { starts.append(id) }
            }
            for (index, start) in starts.enumerated() { list.append(Scene(start, index + 1 < starts.count ? starts[index + 1] - 1 : last)) }
        }
        return list
    }

    /// Puts words into a stretch that couldn't be read before. Everything around it keeps its words, cuts and corrections.
    /// False, with nothing changed, when that stretch isn't waiting for words any more.
    @discardableResult
    public mutating func fill(_ span: Span, with read: Take) -> Bool {
        guard template == nil, let waiting = take.unread, waiting.contains(span) else { return false }
        let old = self
        // A pause can reach across an edge of the stretch, so each side keeps its own part of it. The numbers stay the old ones here.
        func piece(_ from: Double, _ to: Double) -> Take {
            Take(words: old.take.words.compactMap { word in
                if word.start < from && word.end <= from + 0.001 || word.end > to && word.start >= to - 0.001 { return nil }
                var word = word
                (word.start, word.end) = (max(word.start, from) - from, min(word.end, to) - from)
                return word
            }, duration: to - from)
        }
        let left = piece(0, span.start), right = piece(span.end, old.take.duration)
        var whole = left, middle = read
        middle.duration = span.length
        for (next, seam) in [(middle, span.start), (right, span.end)] {
            // Two clips never share a pause.
            if clips.contains(where: { abs($0.start - seam) < 0.01 }) { whole.append(next) } else { whole.join(next) }
        }
        for index in whole.words.indices { whole.words[index].id = index }
        whole.duration = old.take.duration
        whole.unread = Span.joined(waiting.filter { $0 != span } + (read.unread ?? []).map { Span($0.start + span.start, $0.end + span.start) })

        // The left side still opens the list and the right side ends it. A new word belongs to the old one its middle falls in.
        let head = left.words.count, tail = whole.words.count - right.words.count, parts = old.take.words
        func isNew(_ word: Word) -> Bool { word.id >= head && word.id < tail }
        var inside: [Int: [Word]] = [:], at = 0
        (edits.keep, edits.locked, edits.fixed) = ([:], [], [:])
        var seen = Set<Int>(), made = Set<Int>()
        for (index, word) in whole.words.enumerated() {
            let part: Word
            if index >= max(head, tail) { part = right.words[index - tail] }
            else if index < head { part = left.words[index] }
            else {
                let middle = (word.start + word.end) / 2
                while at + 1 < parts.count, parts[at + 1].start <= middle { at += 1 }
                part = parts[at]
            }
            inside[part.id, default: []].append(word)
            if let keep = old.edits.keep[part.id] { edits.keep[word.id] = keep }
            if old.edits.locked.contains(part.id) { edits.locked.insert(word.id) }
            if !isNew(word), let text = old.edits.fixed[part.id] { edits.fixed[word.id] = text }
            // A silence that showed the product still does.
            if part.auto == .shot, word.kind == .pause { whole.words[index].auto = .shot }
            // An "um" that was only sound until now hasn't been looked at.
            guard !isNew(word) || part.kind == word.kind || old.edits.keep[part.id] == false else { continue }
            if old.review?.seen.contains(part.id) == true { seen.insert(word.id) }
            if old.review?.made.contains(part.id) == true { made.insert(word.id) }
        }
        take = whole
        if old.review != nil { review = SeenCuts(seen: seen, made: made) }
        if old.edits.scenes != nil { edits.scenes = scenes(like: old, inside: { inside[$0.id] ?? [] }, mayPart: isNew) }
        return true
    }

    /// Adds a clip with what was heard in it. Nil means its words couldn't be read, or it has no sound.
    public mutating func add(_ clip: Clip, _ other: Take, heard: Bool?) {
        add(clip, other)
        guard let heard else { return }
        hearsFillers = heard && (hearsFillers || !hasTranscript)
        hasTranscript = true
    }

    // MARK: Scenes

    public mutating func moveScenes(_ from: IndexSet, to: Int) {
        var list = scenes
        let moved = from.map { list[$0] }
        let target = to - from.filter { $0 < to }.count
        for index in from.reversed() { list.remove(at: index) }
        list.insert(contentsOf: moved, at: target)
        edits.scenes = list
    }

    /// Starts a new scene at this word.
    public mutating func split(at word: Int) {
        var list = scenes
        guard let index = list.firstIndex(where: { word > $0.first && word <= $0.last }) else { return }
        var tail = Scene(word, list[index].last)
        tail.trimEnd = list[index].trimEnd
        list[index].last = word - 1
        list[index].trimEnd = 0
        list.insert(tail, at: index + 1)
        edits.scenes = list
    }

    /// The silent or wordless piece at this moment, when there is room to divide it there. Words are never divided.
    func divisible(at time: Double) -> Int? {
        take.words.firstIndex { $0.kind != .word && time - $0.start >= 0.1 && $0.end - time >= 0.1 }
    }
    public func canDivide(at time: Double) -> Bool { divisible(at: time) != nil }

    /// Starts a new scene at any moment of a part without words, so a video with no talking can be cut by hand too.
    public mutating func divide(at time: Double) {
        guard let index = divisible(at: time) else { return }
        let id = take.words[index].id, stays = take.kept(edits)[index]
        // Cuts from before there was a review were never asked about. Their new numbers mustn't make them look new.
        if review == nil, !automaticCuts.isEmpty { review = SeenCuts(seen: automaticCuts) }
        var list = scenes
        // Scenes are ranges of ids, so the ids after this one move up to keep the order.
        func moved(_ old: Int) -> Int { old > id ? old + 1 : old }
        for i in list.indices {
            list[i].last = list[i].last >= id ? list[i].last + 1 : list[i].last
            list[i].first = moved(list[i].first)
        }
        edits.keep = Dictionary(uniqueKeysWithValues: edits.keep.map { (moved($0.key), $0.value) })
        edits.fixed = Dictionary(uniqueKeysWithValues: edits.fixed.map { (moved($0.key), $0.value) })
        // What was said about this piece, or looked at, counts for both halves.
        func both(_ ids: Set<Int>) -> Set<Int> { Set(ids.map(moved)).union(ids.contains(id) ? [id + 1] : []) }
        edits.locked = both(edits.locked)
        review = review.map { SeenCuts(seen: both($0.seen), made: both($0.made)) }
        for i in take.words.indices { take.words[i].id = moved(take.words[i].id) }
        var tail = take.words[index]
        (tail.id, tail.start) = (id + 1, time)
        take.words[index].end = time
        take.words.insert(tail, at: index + 1)
        // Each half now stands on its own, whatever happens to the one beside it.
        (edits.keep[id], edits.keep[id + 1]) = (stays, stays)
        edits.scenes = list
        split(at: id + 1)
    }

    public mutating func trim(_ scene: Int, start: Double = 0, end: Double = 0) {
        var list = scenes
        guard let index = list.firstIndex(where: { $0.id == scene }) else { return }
        let before = edits.scenes, length = plan.length
        list[index].trimStart = ((list[index].trimStart + start) * 100).rounded() / 100
        list[index].trimEnd = ((list[index].trimEnd + end) * 100).rounded() / 100
        edits.scenes = list
        // Never past what the scene holds, or the first steps back would seem to do nothing.
        if start > 0 || end > 0, plan.length >= length - 0.001 { edits.scenes = before }
    }

    /// Starts an edit by hand: nothing is cut, and each pause, filler and retake can still be cut with a tap.
    public mutating func keepEverything() {
        for word in take.words where word.kind == .pause || word.auto != nil { edits.keep[word.id] = true }
    }

    public mutating func keep(_ scene: Scene, _ kept: Bool) {
        for word in take.words(in: scene) where !edits.locked.contains(word.id) { edits.keep[word.id] = kept ? nil : false }
        // A silent scene would be dropped again as a pause.
        if kept, take.words(in: scene).allSatisfy({ $0.kind == .pause }) { for word in take.words(in: scene) { edits.keep[word.id] = true } }
        // Bringing back a scene the machine cut has to win over its marks.
        if kept, !take.words(in: scene).contains(where: { $0.kind != .pause && !edits.dropsByItself($0) }) {
            for word in take.words(in: scene) where word.kind != .pause && word.auto != .filler { edits.keep[word.id] = true }
        }
    }
}

extension CutPlan {
    /// Whether something with this time is in the picture now. What stays to the end is still there in the very last picture.
    public func shows(_ span: Span, at time: Double) -> Bool { time >= span.start - 0.001 && (time < span.end || span.end >= length - 0.05) }
}

extension Project {
    /// When an overlay shows in the cut. Nothing when the clip it belongs to is gone.
    public func shown(_ overlay: Overlay, in plan: CutPlan) -> Span? {
        switch overlay.hold {
        case .all: return Span(0, plan.length)
        case .clip:
            guard let clip = clips.firstIndex(where: { overlay.start >= $0.start - 0.001 && overlay.start < $0.end - 0.001 }) else { return nil }
            var at = 0.0, span: Span?
            for piece in plan.pieces {
                if piece.clip == clip { span = Span(span?.start ?? at, at + piece.span.length) } else if span != nil { break }
                at += piece.span.length
            }
            guard var span else { return nil }
            if let delay = overlay.delay { span.start += beat.map { min($0.wait(delay, clips[clip].dressing?.entrance ?? .cut), span.length * 0.7) } ?? min(delay, span.length / 2) }
            return Span(span.start / plan.speed, span.end / plan.speed)
        case nil:
            let at = plan.output(at: overlay.start)
            // One whose moment was cut from the end comes along to the new end.
            let start = at >= plan.length - 0.001 ? max(0, plan.length - overlay.length) : min(at, max(0, plan.length - 0.5))
            return Span(start, start + overlay.length)
        }
    }

    /// Gives an overlay another time in the cut, in the seconds it plays: a new start, a new end, a new length, or the whole video.
    /// One that stayed with its clip has a time of its own from then on. After the whole video it gets back the time it had before.
    public mutating func time(_ id: UUID, start: Double? = nil, end: Double? = nil, length: Double? = nil, whole: Bool? = nil) {
        guard let at = overlays.firstIndex(where: { $0.id == id }) else { return }
        let plan = plan, now = shown(overlays[at], in: plan)
        if overlays[at].hold == .clip, let now { (overlays[at].start, overlays[at].length, overlays[at].delay) = (plan.source(at: now.start), now.length, nil) }
        overlays[at].hold = whole == true ? .all : nil
        // A hair after the beginning would leave it out of the very first picture.
        if let start { overlays[at].start = plan.source(at: start < 0.1 ? 0 : start) }
        if let end, let now { overlays[at].length = max(0.5, end - now.start) }
        if let length { overlays[at].length = max(0.5, length) }
    }
}
