import AVFoundation
import KeelCore
import SwiftUI

@MainActor @Observable
final class EditorModel {
    struct Line: Identifiable { var id: Int; var number: Int; var words: [Word]; var scene: KeelCore.Scene }
    enum Export: Equatable { case idle, working(Double), done(URL, inPhotos: Library.InPhotos), failed(String) }

    private(set) var project: Project
    private(set) var plan = CutPlan(pieces: [])
    private(set) var kept: Set<Int> = []
    private(set) var lines: [Line] = []
    /// What the cut leaves out by itself, and how far its start and end can move. Asked for all the time while the video plays.
    private(set) var removed: [Removed] = []
    @ObservationIgnored private var reach = Project.Reach()
    /// The picture's shape in the preview.
    private(set) var frame: CGSize
    /// The text or sticker being placed by dragging on the preview.
    var placing: UUID?
    /// True while a finger moves the timeline.
    var scrubbing = false
    let player = AVPlayer().plain()
    var showsCut = true { didSet { if showsCut != oldValue { rebuild(from: sourceTime); refreshPlace() } } }
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var length = 0.0
    private(set) var current: Int?
    private(set) var problem: String?
    private(set) var export = Export.idle

    let library: Library
    /// What the preview holds now: the cut, or the original.
    private(set) var playing = CutPlan(pieces: [])
    private(set) var thumbs: [(time: Double, image: Image)] = []
    private var thumbnailSources: [String] = []
    private var thumbed = 0
    private var thumbing: Task<Void, Never>?
    private var history: [Project] = []
    private var undone: [Project] = []
    private var lastChange: (key: String, at: Date)?
    private var building: Task<Void, Never>?
    private var exporting: Task<Void, Never>?
    /// Which export the screen shows. A stopped one can finish late, and must not touch the next.
    private var exportRun = 0
    /// False once the editor has closed. Slow work that ends later must not write over newer edits.
    private var isOpen: Bool { !observers.isEmpty }
    @ObservationIgnored private var observers: [Any] = []

    init(project: Project, library: Library) {
        self.project = project
        self.library = library
        frame = CGSize(width: project.clips[0].info.width, height: project.clips[0].info.height)
        refresh()
    }

    // MARK: First pass

    /// What the first pass would cut. Nil once it has been made, or when there is nothing to take out.
    private(set) var pass: FirstPass?
    /// True while its cuts are marked in the words, waiting for a yes.
    private(set) var isPreviewing = false
    private(set) var passNote: String?
    /// The words the last edit took out, until the note about them fades.
    struct CutNote: Equatable { let id = UUID(); let words: Set<Int>; let saved: Double }
    var cutNote: CutNote?
    private var leaving: Set<Int> = []
    private var passAfterReading = false

    /// Marks the cuts without making them. A video that was never read is read first.
    func previewPass() {
        pause()
        passNote = nil
        guard project.deferredSpeech != true else { passAfterReading = true; startReading(); return }
        guard let pass else { passNote = "No long pauses, ums or retakes to take out."; Spoken.say(passNote!); return }
        isPreviewing = true
        Spoken.say("\(pass.cuts.count) marked to cut. Nothing is cut yet")
    }

    /// Leaves something in, or marks it again. The words of one retake go together.
    func leave(_ word: Word) {
        guard isPreviewing, let pass, pass.cuts.contains(word.id) || leaving.contains(word.id) else { return }
        var group: Set<Int> = [word.id]
        if word.auto == .retake, let at = project.take.words.firstIndex(where: { $0.id == word.id }) {
            let words = project.take.words
            func joins(_ word: Word) -> Bool { word.auto == .retake || word.kind == .pause && (pass.cuts.contains(word.id) || leaving.contains(word.id)) }
            for index in stride(from: at - 1, through: 0, by: -1) { guard joins(words[index]) else { break }; group.insert(words[index].id) }
            for index in words.indices.dropFirst(at + 1) { guard joins(words[index]) else { break }; group.insert(words[index].id) }
        }
        if leaving.contains(word.id) { leaving.subtract(group) } else { leaving.formUnion(group) }
        self.pass = project.firstPass(leaving: leaving)
    }

    func applyPass() {
        guard isPreviewing, let pass, !pass.cuts.isEmpty else { return }
        update(by: .person) { $0.edits = pass.edits }
    }

    func cancelPass() { refreshPass() }

    private func refreshPass() {
        (isPreviewing, leaving) = (false, [])
        pass = project.wantsFirstPass ? project.firstPass() : nil
        if pass?.cuts.isEmpty == true { pass = nil }
    }

    /// Cuts everything in a line that isn't locked, or brings the line back.
    func cutLine(_ line: Line, _ cut: Bool) {
        guard let scene = project.scenes.first(where: { $0.id == line.id }) else { return }
        update { if cut { $0.keep(scene, false) } else { $0.restore(scene) } }
    }

    // MARK: Review

    /// True while LineCut has cut something nobody has said yes to. Nothing can be saved until then.
    private(set) var needsReview = false
    /// The cuts to look at, one by one. They stay in the list when they are put back.
    private(set) var review: [ReviewItem] = []
    private(set) var reviewAt: Int?
    private var asked: Set<Int> = []
    private var opened: Set<Int> = []
    /// Lines that only begin the same. Nothing about them is cut, so the list is made once, when the review opens.
    private var alike: [ReviewItem] = []
    /// Everything to look at, in the order it was said. The pauses come last, as one.
    private var stops: [ReviewItem] {
        let cuts = project.reviewItems(asked), words = Set(project.take.words.map(\.id))
        let spoken = cuts.filter { $0.why != .pause } + alike.filter { words.isSuperset(of: $0.ids) }
        return spoken.sorted { $0.span.start < $1.span.start } + cuts.filter { $0.why == .pause }
    }
    var reviewItem: ReviewItem? { reviewAt.flatMap { review.indices.contains($0) ? review[$0] : nil } }
    /// Something is still cut that hasn't been agreed to. Once everything is back in, there is nothing left to hold the export.
    var holdsExport: Bool { reviewAt != nil && needsReview }
    var unopened: Int { review.count { !opened.contains($0.id) } }
    func isCut(_ item: ReviewItem) -> Bool { !item.ids.contains(where: kept.contains) }

    func startReview() {
        guard needsReview, reviewAt == nil else { return }
        pause()
        refreshPass()
        showsCut = true
        (asked, opened, alike) = (project.unreviewed, [], project.alikeItems)
        review = stops
        look(at: 0)
    }

    func look(at index: Int) {
        guard review.indices.contains(index) else { return }
        reviewAt = index
        opened.insert(review[index].id)
        Spoken.say(review[index].told(index, of: review.count))
    }

    func leaveReview() { (review, reviewAt, asked, opened, alike, stopAt) = ([], nil, [], [], [], nil) }

    /// The one way past the review.
    func confirmReview() {
        guard reviewAt != nil else { return }
        pause()
        project.confirmCuts(asked: Set(alike.flatMap(\.ids)))
        needsReview = project.needsReview
        library.save(project)
        leaveReview()
        Spoken.say("Cuts confirmed. You can export now")
    }

    /// Plays the earlier try at a line in place of the later one, or goes back.
    func swapTakes(_ item: ReviewItem) { update(by: .person) { $0.swapTakes(item) } }

    /// Puts the cut back in the video, or takes it out again.
    func flip(_ item: ReviewItem) {
        // Cutting the earlier try while it stands in for the later one would lose the line.
        if project.usesEarlier(item) { swapTakes(item); return }
        let back = isCut(item)
        update { project in
            for word in project.take.words where item.ids.contains(word.id) && !project.edits.locked.contains(word.id) {
                project.edits.keep[word.id] = back ? true : project.edits.dropsByItself(word) ? nil : false
            }
        }
    }

    /// Where playing stops by itself. After that, or anything else that ends it, there is sound again.
    private var stopAt: Double? { didSet { if stopAt == nil { player.volume = 1 } } }
    private var once: Task<Void, Never>?
    /// Words, a sticker or the captions were just changed. The play sign stays off them until the video plays or the tool closes.
    var bare = false
    /// Plays from just before the cut to just after it. For two lines that begin the same, that is both of them.
    func hear(_ item: ReviewItem) { hear(item.span, room: 2) { [weak self] in self?.reviewItem?.id == item.id } }

    /// Plays the sentence that was found for a must-say line.
    func hear(_ heard: BriefLine.Heard) {
        let words = project.take.words
        guard let first = words.first(where: { $0.id == heard.first }), let last = words.first(where: { $0.id == heard.last }) else { return }
        hear(Span(first.start, last.end), room: 0.15)
    }

    private func hear(_ span: Span, room: Double, while wanted: @escaping () -> Bool = { true }) {
        playOnce { [weak self] in
            guard let self, wanted() else { return nil }
            return Span(playing.output(at: span.start) - room, playing.output(at: span.end) + room)
        }
    }

    /// Plays one part and stops at its end.
    private func playOnce(silently: Bool = false, _ part: @escaping () -> Span?) {
        pause()
        once = Task {
            // What was just changed is still on its way into the preview.
            while isOpen, let work = building { await work.value }
            guard isOpen, !Task.isCancelled, let part = part() else { return }
            seek(max(0, part.start))
            stopAt = min(length, part.end)
            if silently { player.volume = 0 }
            player.play()
            isPlaying = true
        }
    }

    private func refreshReview() {
        needsReview = project.needsReview
        guard let was = reviewItem?.id else { return }
        asked = asked.union(project.unreviewed).intersection(project.take.words.map(\.id))
        review = stops
        if review.isEmpty { leaveReview() } else { reviewAt = review.firstIndex { $0.id == was } ?? min(reviewAt ?? 0, review.count - 1) }
    }

    var edits: Edits { project.edits }
    var cutLength: Double { plan.length }
    var rawLength: Double { project.original.length }
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    /// The moment of the source under the playhead.
    var sourceTime: Double { playing.source(at: time) }

    private func refresh() {
        plan = project.plan
        let take = project.take
        kept = Set(zip(take.words, take.kept(edits)).filter(\.1).map(\.0.id))
        lines = project.scenes.enumerated().map { Line(id: $1.id, number: $0 + 1, words: take.words(in: $1), scene: $1) }
        (removed, reach) = (project.removed, project.reach)
        refreshPass()
        refreshReview()
        refreshPlace()
    }

    /// The line under the playhead, which changes far less often than the word.
    private(set) var currentLine: Int?
    /// What the buttons under the film can do at the playhead. This changes now and then and the playhead twenty times a second,
    /// so the page and the menu bar ask here and are left alone while the video plays.
    struct Able: Equatable { var start = false, end = false, split = false, remove = false }
    private(set) var able = Able()
    private func refreshPlace() {
        let now = Able(start: canTrim(.start), end: canTrim(.end), split: canSplit, remove: removableScene != nil)
        if now != able { able = now }
        let line = current.flatMap { id in lines.first { $0.scene.first <= id && id <= $0.scene.last }?.id }
        if line != currentLine { currentLine = line }
    }

    func open() {
        guard observers.isEmpty else { return }
        observers.append(player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now.seconds) }
        })
        // A call or another app's sound stops the player without asking.
        observers.append(NotificationCenter.default.addObserver(forName: AVPlayer.rateDidChangeNotification, object: player, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVPlayer.rateDidChangeReasonKey] as? AVPlayer.RateDidChangeReason
            MainActor.assumeIsolated {
                guard let self, reason == .audioSessionInterrupted || reason == .appBackgrounded, self.player.rate == 0 else { return }
                self.pause()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem else { return }
                self.pause()
            }
        })
        rebuild(from: nil)
        thumbnailSources = project.clips.map(\.file)
        loadThumbs()
        if needsReview { Spoken.say("First cut ready. Review the cuts before you export") }
    }

    func close() {
        player.pause()
        isPlaying = false
        if let clock = observers.first { player.removeTimeObserver(clock) }
        observers.dropFirst().forEach(NotificationCenter.default.removeObserver)
        observers = []
        building?.cancel()
        thumbing?.cancel()
        thumbing = nil
        reading?.cancel()
        adding?.cancel()
        library.unfinished = nil
        cancelExport()
        library.letGo(exportOwner)
    }

    /// Where the playhead was just sent. Until it gets there, the player still reports the old place, and a new preview its beginning.
    private var landing: (at: Double, until: Date)?

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, building == nil else { return }
        if let landing, abs(seconds - landing.at) > 0.1, .now < landing.until { return }
        landing = nil
        setPosition(seconds)
        if let stopAt, seconds >= stopAt { pause() }
    }

    // Split and Remove can be invoked before AVPlayer reports the next tick.
    private func setPosition(_ seconds: Double) {
        time = min(max(0, seconds), length)
        let at = sourceTime
        let next = project.take.words.last { $0.start <= at + 0.02 }?.id
        if next != current { current = next }
        refreshPlace()
    }

    func pause() { once?.cancel(); player.pause(); isPlaying = false; stopAt = nil }

    func toggle() {
        if isPlaying { pause(); return }
        once?.cancel()
        if time >= length - 0.05 { seek(0) }
        bare = false
        player.play()
        isPlaying = true
    }

    /// Where the playhead is, in words.
    var place: String {
        let whole = "\(Spoken.time(time)) of \(Spoken.time(length))", count = playing.pieces.count
        guard count > 1 else { return whole }
        var end = 0.0
        let at = playing.pieces.firstIndex { end += $0.span.length / playing.speed; return time < end - 0.001 } ?? count - 1
        return "\(whole), piece \(at + 1) of \(count)"
    }

    func seek(_ to: Double) {
        guard to.isFinite else { return }
        stopAt = nil
        setPosition(to)
        landing = (time, .now + 1)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// The start of the piece before or after the playhead.
    func jump(_ step: Int) {
        var starts = [0.0]
        for piece in playing.pieces { starts.append(starts.last! + piece.span.length / playing.speed) }
        if let to = step < 0 ? starts.last(where: { $0 < time - 0.1 }) : starts.first(where: { $0 > time + 0.02 }) { seek(to) }
    }

    /// Moving through the video from the keyboard.
    var playKeys: [KeyPress] {
        func move(_ key: String, _ held: UIKeyModifierFlags = [], _ seconds: Double) -> KeyPress { KeyPress(key: key, held: held) { [self] in seek(time + seconds) } }
        return [move(KeyPress.left, [], -1), move(KeyPress.right, [], 1), move(KeyPress.left, .shift, -5), move(KeyPress.right, .shift, 5),
                KeyPress(key: ",") { [self] in pause(); seek(time - 1.0 / 30) }, KeyPress(key: ".") { [self] in pause(); seek(time + 1.0 / 30) },
                KeyPress(key: KeyPress.up) { [self] in jump(-1) }, KeyPress(key: KeyPress.down) { [self] in jump(1) },
                KeyPress(key: KeyPress.left, held: .command) { [self] in seek(0) }, KeyPress(key: KeyPress.right, held: .command) { [self] in seek(length) }]
    }

    /// The word under the playhead.
    var wordHere: Word? { project.take.words.first { $0.id == current && $0.kind == .word } }

    /// To the word before or after, passing over what is cut while the cut plays.
    func step(_ way: Int) {
        let words = project.take.words.filter { $0.kind == .word && (!showsCut || kept.contains($0.id)) }
        let starts = words.map { playing.output(at: $0.start) }
        go(starts, way)
    }
    func stepLine(_ way: Int) {
        go(lines.compactMap { line in line.words.first { $0.kind == .word && (!showsCut || kept.contains($0.id)) }.map { playing.output(at: $0.start) } }, way)
    }
    private func go(_ starts: [Double], _ way: Int) {
        pause()
        if let to = way < 0 ? starts.last(where: { $0 < time - 0.05 }) : starts.first(where: { $0 > time + 0.05 }) { seek(to + 0.01) }
    }

    func play(from word: Word) {
        seek(playing.output(at: word.start))
        if !isPlaying { toggle() }
    }

    // MARK: Editing

    /// Every edit goes through here, so everything can be undone. Changes that share a key, like one drag of a slider, undo together.
    /// VoiceOver hears `said` first, for an edit that has a name.
    func update(_ key: String? = nil, by maker: Project.Maker = .rule, said: String? = nil, _ edit: (inout Project) -> Void) {
        let before = project
        edit(&project)
        guard project != before else { return }
        project.setApart(since: before)
        if project.look != before.look || project.overlays != before.overlays { bare = true }
        project.noteCuts(since: before, by: maker)
        if let key, let last = lastChange, last.key == key, Date.now.timeIntervalSince(last.at) < 1 {} else { history.append(before) }
        lastChange = key.map { ($0, .now) }
        undone = []
        let (had, long) = (kept, cutLength)
        changed()
        if key == nil, !tell(before, had, long, first: said.map { "\($0). " } ?? ""), let said { Spoken.say(said) }
        // Dragging a slider changes many things at once and says enough by itself.
        let gone = had.subtracting(kept)
        if key == nil, !gone.isEmpty, cutLength < long { cutNote = CutNote(words: gone, saved: long - cutLength) }
    }

    func change(by maker: Project.Maker = .rule, _ edit: (inout Edits) -> Void) { update(by: maker) { edit(&$0.edits) } }

    /// Says which words came or went. After reading, or adding a clip, the words themselves are different.
    @discardableResult private func tell(_ before: Project, _ had: Set<Int>, _ long: Double, first: String = "") -> Bool {
        guard before.take == project.take,
              let news = EditNews.text(project.take.words, had: had, kept: kept, before: long, after: cutLength, name: { [edits] in edits.text($0) }) else { return false }
        Spoken.say(first + news)
        return true
    }

    private func step(to next: Project, _ name: String) {
        let (before, had, long) = (project, kept, cutLength)
        project = next
        project.carryReview(from: before)
        lastChange = nil
        // Back at the very cut that was exported, it is exported again.
        changed(exported: next.exported)
        if !tell(before, had, long, first: "\(name). ") { Spoken.say(name) }
    }

    func undo() {
        guard let last = history.popLast() else { return }
        undone.append(project)
        step(to: last, "Undone")
    }

    func redo() {
        guard let next = undone.popLast() else { return }
        history.append(project)
        step(to: next, "Redone")
    }

    var canSplit: Bool {
        let at = sourceTime
        guard showsCut, let current, let words = lines.first(where: { $0.words.contains { $0.id == current } })?.words.filter({ kept.contains($0.id) }) else { return false }
        // With nothing to see on one side, the film looks the same afterwards.
        return words.contains { $0.start < at - 0.05 } && words.contains { $0.end > at + 0.05 } && (project.canDivide(at: at) || startsWord)
    }
    private var startsWord: Bool { current.map { id in !lines.contains { $0.id == id } } ?? false }
    func split() {
        guard canSplit else { return }
        let at = sourceTime
        if project.canDivide(at: at) { update { $0.divide(at: at) } } else if let current { update { $0.split(at: current) } }
    }

    /// Whether the video can start or end at the playhead: something goes, and something is left.
    func canTrim(_ end: Project.End) -> Bool { length > 0 && project.canTrim(to: end, at: sourceTime, reach: reach) }
    func canTrim(_ end: Project.End, with word: Word) -> Bool { project.canTrim(to: end, with: word.id, reach: reach) }

    /// Makes the video start or end at the playhead, or with a word. The original has no start of its own, so it makes room for the cut.
    func trim(_ end: Project.End, with word: Word? = nil) {
        let at = sourceTime
        guard word.map({ canTrim(end, with: $0) }) ?? canTrim(end) else { return }
        pause()
        showsCut = true
        update(said: end == .start ? "The video starts here" : "The video ends here") {
            if let word { $0.trim(to: end, with: word.id) } else { $0.trim(to: end, at: at) }
        }
        // On the first or the last picture, which is what was just chosen.
        rebuild(from: end == .start ? nil : plan.pieces.last.map { $0.span.end - 0.02 }, wait: true)
    }

    /// Whether any of the sentence a word is in still plays.
    func playsSentence(of word: Word) -> Bool { project.plays(sentence: project.sentence(around: word.id)) }
    /// Cuts the whole sentence, or brings it back.
    func flipSentence(of word: Word) {
        let sentence = project.sentence(around: word.id), plays = project.plays(sentence: sentence)
        update { $0.keep(sentence: sentence, !plays) }
    }
    /// The word that was just cut, while more of its sentence is still there to go with it.
    var cutFromSentence: Word? {
        guard let note = cutNote, note.words.count <= 3, project.template == nil else { return nil }
        let words = project.take.words.filter { $0.kind == .word && note.words.contains($0.id) }
        return words.count == 1 && playsSentence(of: words[0]) ? words[0] : nil
    }

    /// The scene under the playhead, when removing it would leave something to watch.
    var removableScene: KeelCore.Scene? {
        // A piece starts and ends with a breath, which is counted with the words before it. What is seen there is this piece.
        let at = sourceTime, here = plan.pieces.first { $0.span.start <= at + 0.001 && $0.span.end > at } ?? plan.pieces.last { $0.span.end <= at + 0.05 && $0.span.end > at - 0.05 }
        let near = here.flatMap { piece in project.take.words.filter { $0.start < piece.span.end && $0.end > piece.span.start && kept.contains($0.id) }.min { $0.away(from: at) < $1.away(from: at) } }
        guard showsCut, let current = near?.id ?? current, let line = lines.first(where: { $0.scene.first <= current && current <= $0.scene.last }) else { return nil }
        func plays(_ line: Line) -> Bool { line.words.contains { kept.contains($0.id) } }
        return plays(line) && lines.contains { $0.id != line.id && plays($0) } ? line.scene : nil
    }
    func removeScene() { if let scene = removableScene { update { $0.keep(scene, false) } } }

    // MARK: Text, stickers and photos

    /// What new text says until something is typed.
    static let newText = "Your text"

    /// Where the playhead is in the cut, also while the original plays.
    var cutTime: Double { plan.output(at: sourceTime) }

    /// At the playhead, and ready to be changed. Like every edit, it covers nothing that is there.
    func add(_ kind: Overlay.Kind, _ text: String = "", file: String? = nil, size: Double) {
        pause()
        // Right at the beginning is the beginning. At the very end, after playing it all, it gets the last seconds and not just the last picture.
        let time = cutTime, now = time < 0.1 ? 0 : time > plan.length - 0.5 ? max(0, plan.length - 3) : time
        showsCut = true
        let overlay = Overlay(kind: kind, text: text, file: file, size: size, start: plan.source(at: now))
        update { $0.overlays.append(overlay) }
        placing = overlay.id
    }
    func addText() { add(.text, Self.newText, size: 0.09) }

    /// Opens one for changes, with the playhead where it can be seen. The original has none of them, so it makes room for the cut.
    func open(_ overlay: Overlay) {
        pause()
        placing = overlay.id
        let to = bestTime(for: overlay)
        if !showsCut {
            showsCut = true
            rebuild(from: plan.source(at: to))
        } else if to != cutTime { seek(to) }
    }

    /// Where the playhead shows it. One that fades or pops in is hardly there on its first frames.
    private func bestTime(for overlay: Overlay) -> Double {
        guard let span = project.shown(overlay, in: plan) else { return cutTime }
        let arrived = overlay.arrival(span.length)
        return cutTime < span.start + arrived - 0.001 || cutTime >= span.end ? span.start + arrived : cutTime
    }

    /// Right after a change, so the preview shows what it did. Something with an animation plays it.
    func show(_ id: Overlay.ID) {
        guard let overlay = project.overlays.first(where: { $0.id == id }) else { return }
        if let span = project.shown(overlay, in: plan), overlay.arrival(span.length) > 0 { return enter(span, overlay.arrival(span.length)) }
        let to = bestTime(for: overlay)
        guard !showsCut || to != cutTime else { return }
        pause()
        showsCut = true
        rebuild(from: plan.source(at: to), wait: true)
    }

    /// The same for the captions: the one at the playhead comes in, or the next that shows for long enough.
    func showCaption() {
        let look = project.look, now = cutTime, all = project.captions(plan).filter { $0.end - $0.start >= CaptionPainter.shortest }
        guard look.style != .off, look.motion != .none, let one = all.first(where: { $0.end > now }) ?? all.last else { return }
        enter(Span(one.start, one.end), look.motion.arrival(one.end - one.start))
    }

    /// Plays how something comes in, without sound, and stops when all of it is there.
    private func enter(_ span: Span, _ arrival: Double) {
        if building != nil || !showsCut {
            showsCut = true
            rebuild(from: plan.source(at: span.start), wait: true)
        }
        bare = true
        playOnce(silently: true) { span.entrance(arrival) }
    }

    /// The one on top at a point of the picture, as shares of its width and height. Words that fill the picture leave the point to playing.
    func overlay(at point: CGPoint) -> Overlay? {
        guard showsCut else { return nil }
        let now = cutTime, size = project.picture
        return project.overlays.last { overlay in
            guard let span = project.shown(overlay, in: plan), plan.shows(span, at: now),
                  let box = CaptionPainter.frame(of: overlay, in: size, folder: library.folder(project)),
                  box.width * box.height < size.width * size.height / 2 else { return false }
            return box.insetBy(dx: -size.height / 60, dy: -size.height / 60).contains(CGPoint(x: point.x * size.width, y: point.y * size.height))
        }
    }

    /// The text, sticker or photo being changed, by name. While there is one, Remove takes it and not a piece of the video.
    var placed: String? {
        guard let placing, let kind = project.overlays.first(where: { $0.id == placing })?.kind else { return nil }
        return kind.rawValue
    }
    var canRemove: Bool { placed != nil || able.remove }
    func remove() {
        guard placed != nil, let id = placing else { return removeScene() }
        placing = nil
        update { $0.overlays.removeAll { $0.id == id } }
    }

    /// Puts back everything cut between two source moments.
    func restore(_ gap: Span) {
        // Work this out first: the project can't be read while it is being changed.
        let back = project.take.words.filter { word in
            let middle = (word.start + word.end) / 2
            return !kept.contains(word.id) && middle > gap.start && middle < gap.end
        }.map(\.id)
        change { edits in for id in back { edits.keep[id] = true } }
    }

    /// Brings back the cut sentence that says a brief line. False when the take never says it.
    func putBack(_ line: String) -> Bool {
        guard let next = project.restoring(line) else { return false }
        update { $0.edits = next }
        return true
    }

    /// The person listened, and the sentence does say this line. The video stays the same, so nothing has to be rebuilt.
    func agree(_ line: BriefLine) {
        let before = project
        project.agree(line)
        guard project != before else { return }
        history.append(before)
        (undone, lastChange) = ([], nil)
        library.save(project)
    }

    private func loadThumbs() {
        guard thumbing == nil, thumbed < project.clips.count else { return }
        thumbing = Task {
            // A clip added meanwhile is picked up here too.
            while !Task.isCancelled, thumbed < project.clips.count {
                let clip = project.clips[thumbed]
                thumbs.removeAll { $0.time >= clip.start }
                let maker = AVAssetImageGenerator(asset: AVURLAsset(url: file(clip.file)))
                maker.appliesPreferredTrackTransform = true
                maker.maximumSize = CGSize(width: 160, height: 160)
                (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (CMTime(value: 1, timescale: 2), CMTime(value: 1, timescale: 2))
                let times = Filmstrip.moments(in: clip.info.duration).map { CMTime(seconds: $0, preferredTimescale: 600) }
                for await result in maker.images(for: times) {
                    if Task.isCancelled { maker.cancelAllCGImageGeneration(); return }
                    if case .success(let asked, let image, _) = result { thumbs.append((clip.start + asked.seconds, Image(decorative: image, scale: 1))) }
                }
                if Task.isCancelled { return }
                thumbed += 1
            }
            thumbing = nil
        }
    }

    private func changed(exported: Date? = nil) {
        // Undoing an append can replace a clip at the same index. Invalidate
        // only the changed tail, including any generator still working on it.
        let sources = project.clips.map(\.file)
        if sources != thumbnailSources {
            let shared = zip(thumbnailSources, sources).prefix { $0.0 == $0.1 }.count
            if shared < thumbnailSources.count {
                thumbing?.cancel()
                thumbing = nil
                thumbed = min(thumbed, shared)
                let boundary = shared == 0 ? 0 : project.clips[shared - 1].end
                thumbs.removeAll { $0.time >= boundary }
            }
            thumbnailSources = sources
        }
        if case .working = export {} else { export = .idle }
        project.exported = exported
        loadThumbs()
        // Another tune can start the first photo earlier. Someone at the start stays there, or Play would leave out the first beat.
        let at = project.template != nil && time < 0.02 ? nil : sourceTime
        refresh()
        cutNote = nil
        library.save(project)
        rebuild(from: at, wait: true)
    }

    private var adding: Task<Void, Never>?
    var isAdding: Bool { adding != nil }
    var addingNote: String?

    /// Goes on while the person edits, whichever tool opens or closes.
    func startAdding(_ load: @escaping Library.Load) {
        guard adding == nil else { return }
        (addingNote, library.unfinished) = (nil, .adding)
        adding = Task {
            do { try await append(load); if isOpen, !Task.isCancelled { Spoken.say("The video is added") } }
            catch { if isOpen, !Task.isCancelled { addingNote = Library.explain(error) } }
            adding = nil
            if isOpen, library.unfinished == .adding { library.unfinished = nil }
        }
    }

    private func append(_ load: @escaping Library.Load) async throws {
        let read = try await library.read(load, for: project)
        // Nothing will ever point to this copy, so it doesn't stay behind.
        guard isOpen, !Task.isCancelled, project.hasRoom(for: read.clip.info) else {
            try? FileManager.default.removeItem(at: file(read.clip.file))
            if isOpen, !Task.isCancelled { throw MediaError.tooLongTogether }
            return
        }
        update {
            $0.add(read.clip, read.take, heard: read.heard)
            if $0.deferredSpeech == true, let last = $0.take.words.last { $0.edits.keep[last.id] = true }
        }
    }

    /// Newly read words that wait for an answer, because using them starts the person's own cuts over.
    private(set) var newWords: [Library.Read]?
    var readingNote: String?

    private var reading: Task<Void, Never>?
    var isReading: Bool { reading != nil }
    var readingStep: String { library.stage?.title ?? "Reading the words" }

    func startReading() {
        startReading {
            await self.readAgain()
            if self.passAfterReading, self.isOpen, self.project.deferredSpeech != true { self.previewPass() }
            self.passAfterReading = false
        }
    }

    /// Reads only what couldn't be read before. Every cut and correction stays.
    func readMissing() {
        startReading {
            self.readingNote = nil
            let failed = "LineCut still couldn't read that part. Nothing was changed."
            do {
                let reads = try await self.library.readMissing(self.project)
                guard self.isOpen, !Task.isCancelled else { return }
                // Goes into the project as it is now, with every edit made meanwhile.
                var next = self.project
                for read in reads { next.fill(read.span, with: read.take) }
                guard next != self.project else { self.readingNote = failed; return }
                self.update { $0 = next }
                Spoken.say("The missing words are ready")
            } catch { if self.isOpen, !Task.isCancelled { self.readingNote = failed } }
        }
    }

    /// Goes on while the person edits, whichever sheet opens or closes.
    private func startReading(_ work: @escaping () async -> Void) {
        guard reading == nil else { return }
        reading = Task {
            let wasDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = wasDisabled; reading = nil }
            await work()
        }
    }

    private func readAgain() async {
        readingNote = nil
        let failed = project.deferredSpeech == true ? "LineCut couldn't read any words in this video. Nothing was changed." : "LineCut still couldn't read the words. Nothing was changed."
        do {
            let reads = try await library.readAgain(project)
            guard isOpen, !Task.isCancelled else { return }
            guard reads.contains(where: { $0.heard != nil && $0.take.hasWords }) else { readingNote = failed; return }
            if project.hasOwnCuts, project.deferredSpeech != true { newWords = reads } else { use(reads) }
        } catch { if isOpen, !Task.isCancelled { readingNote = failed } }
    }

    /// Without words the cuts stay.
    func answer(with words: [Library.Read]?) {
        if let words { use(words) }
        newWords = nil
    }

    /// Goes into the project as it is now, with everything added while the words were being read.
    private func use(_ reads: [Library.Read]) {
        var next = project
        guard next.use(reads) else { readingNote = "The clips changed while LineCut was reading. Try again."; return }
        update { $0 = next }
        Spoken.say("The words are ready")
    }

    /// Returns whether Apple's model picked the lines.
    func shorten(to seconds: Double) async -> Bool? {
        let before = project
        let result = await Shortener.fit(before, to: seconds)
        guard isOpen, !Task.isCancelled, project == before else { return nil }
        change(by: .fitter) { $0 = result.edits }
        return result.smart
    }

    /// Saves a short as a cut of its own and leaves this one alone.
    func saveCopy(title: String, _ edit: (inout Project) -> Void) -> Bool {
        var next = project
        edit(&next)
        next.noteCuts(since: project, by: .fitter)
        return library.duplicate(next, title: title)
    }

    func isCut(_ aside: Shortener.Aside) -> Bool { !aside.ids.contains(where: kept.contains) }
    func set(_ aside: Shortener.Aside, kept: Bool) { update { for id in aside.ids { $0.edits.keep[id] = kept } } }

    struct CoverResult: Equatable { let url: URL, inPhotos: Library.InPhotos }

    /// The preview doesn't show the cover, so nothing has to be rebuilt.
    func keep(_ cover: Cover) {
        guard project.cover != cover else { return }
        project.cover = cover
        library.save(project)
    }

    /// Saves the picture to Photos and shows it in the project list.
    func save(_ cover: Cover, picture: CGImage, small: CGImage) async -> CoverResult? {
        guard let url = try? ProjectStore.exportURL("LineCut cover.jpg"), let data = UIImage(cgImage: picture).jpegData(compressionQuality: 0.95),
              (try? data.write(to: url)) != nil else { return nil }
        keep(cover)
        try? UIImage(cgImage: small).jpegData(compressionQuality: 0.8)?.write(to: library.poster(project), options: .atomic)
        return CoverResult(url: url, inPhotos: await library.addToPhotos(url, isPicture: true))
    }

    var folder: URL { library.folder(project) }
    func file(_ name: String) -> URL { library.folder(project).appending(path: name) }

    private static let lost = "A video in this project is missing or damaged, so it can't play. Start a new project from the original video."
    private func hasLostVideo() async -> Bool {
        for clip in project.clips where (try? await Media.info(AVURLAsset(url: file(clip.file)))) == nil { return true }
        return false
    }

    private func rebuild(from source: Double?, wait: Bool = false) {
        building?.cancel()
        building = Task {
            if wait { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            let next = showsCut ? plan : project.original
            guard !next.pieces.isEmpty else {
                player.replaceCurrentItem(with: nil)
                (playing, length, time, isPlaying, building) = (next, 0, 0, false, nil)
                current = nil
                refreshPlace()
                problem = "Everything is cut. \(onMac ? "Click" : "Tap") a word to bring it back."
                return
            }
            do {
                let folder = library.folder(project)
                let video = try await CutVideo.build(project, plan: next, folder: folder,
                                                     painter: showsCut ? CaptionPainter(project, plan: next, folder: folder) : CaptionPainter(),
                                                     finish: showsCut ? project.finish : Finish(), sounds: showsCut ? project.sounds : [], shortSide: 720, includeCutaway: showsCut, styled: showsCut, strict: false)
                guard !Task.isCancelled else { return }
                playing = next
                frame = video.size
                length = video.duration
                problem = nil
                player.replaceCurrentItem(with: video.item())
                seek(source.map(next.output) ?? 0)
                if isPlaying { player.play() }
            } catch {
                guard !Task.isCancelled else { return }
                problem = await hasLostVideo() ? Self.lost : "The preview couldn't be built. Go back and open this cut again."
            }
            building = nil
        }
    }

    // MARK: Export

    /// The shorter side of the sharpest clip, which decides whether 4K is worth offering.
    var sharpest: Double { project.clips.map { min($0.info.width, $0.info.height) }.max() ?? 1080 }

    /// Keeps this page's finished video apart from another window's.
    private let exportOwner = UUID()

    func startExport(shortSide: Double) {
        if case .working = export { return }
        guard !needsReview else { return }
        player.pause()
        isPlaying = false
        export = .working(0)
        exportRun += 1
        let run = exportRun, made = project
        exporting = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { if run == exportRun { UIApplication.shared.isIdleTimerDisabled = false } }
            do {
                let (url, inPhotos) = try await library.export(made, for: exportOwner, shortSide: shortSide, toPhotos: !onMac) { done in
                    if run == self.exportRun, case .working = self.export { self.export = .working(done) }
                }
                guard run == exportRun else {
                    guard inPhotos == .saved else { return }
                    library.savedAnyway(made)
                    if project == made { project.exported = .now }
                    return
                }
                let saved = inPhotos == .saved
                if saved { markExported() } else if !onMac { library.saveWentWrong() }
                export = .done(url, inPhotos: inPhotos)
                Spoken.say(saved ? "Saved to Photos" : "Your video is ready")
                Notices.post(saved ? "Your video is saved to Photos" : "Your video is ready", project.title)
            } catch {
                guard run == exportRun else { return }
                let lost = error is CancellationError ? false : await hasLostVideo()
                guard run == exportRun else { return }
                export = error is CancellationError ? .idle : .failed(lost ? Self.lost : error.isOutOfSpace ? Library.explain(error) : error.localizedDescription)
                if case .failed(let why) = export { library.saveWentWrong(); Spoken.say("That didn't save. \(why)") }
            }
        }
    }

    /// The finished video is somewhere the person can find it.
    func markExported() { project.exported = .now; library.save(project); Usual.learn(from: project); library.savedWell(project.id) }

    @discardableResult func addExportToPhotos(_ url: URL) async -> Library.InPhotos {
        let result = await library.addToPhotos(url)
        if result == .saved { markExported() } else { library.saveWentWrong() }
        if !onMac, case .done(url, _) = export { export = .done(url, inPhotos: result) }
        return result
    }

    func cancelExport() {
        guard case .working = export else { return }
        exporting?.cancel()
        exportRun += 1
        export = .idle
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

private extension Word {
    /// How far a moment is from it. Zero inside.
    func away(from time: Double) -> Double { max(start - time, time - end, 0) }
}
