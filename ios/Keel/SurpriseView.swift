import AVFoundation
import KeelCore
import Photos
import PhotosUI
import SwiftUI
import Vision

/// Makes one short video from a day in someone's photos. Everything happens on the device.
@MainActor @Observable final class SurpriseMaker {
    enum Step { case welcome, working, ready, nothing, denied, failed }
    private(set) var step = Step.welcome
    private(set) var note = ""
    /// Why none of the photos someone chose could be used.
    private(set) var trouble: String?
    private(set) var title = ""
    /// Where the photos come from, after how many there are.
    private(set) var detail = ""
    /// How many the style really shows.
    var facts: String { let count = min(items.count, template.room(Surprise.texts(template, title: title))); return "\(count) \(count == 1 ? "photo" : "photos") \(detail)" }
    private(set) var template = Template.recap
    private(set) var items: [TemplateItem] = []
    var showsVideo: Bool { step == .ready || (step == .working && !items.isEmpty) }
    let player = AVQueuePlayer().plain()
    /// Always this week's photos, for Templates. Otherwise a day of its own choosing.
    let week: Bool
    init(week: Bool = false) { self.week = week }

    private var moments: [Surprise.Moment] = []
    private var at = -1
    private var ranks: [UUID: Double] = [:]
    /// The photos of the day shown. Empty for photos someone picked.
    private var shown: [String] = []
    private var looper: AVPlayerLooper?
    private var folder: URL?
    private var work: Task<Void, Never>?

    static var allowed: Bool { [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }
    var isLimited: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited }
    var fromLibrary: Bool { !shown.isEmpty }
    var seconds: Int { Int(template.slots(Surprise.texts(template, title: title)).reduce(0) { $0 + $1.length }.rounded()) }

    private static let key = "surprise.hidden"
    private(set) var hidden = Set(UserDefaults.standard.stringArray(forKey: key) ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: Self.key) }
    }

    /// The styles shown so far, newest last, and a photo of the last day. Kept so the next visit differs.
    private static let seenKey = "surprise.seen", lastKey = "surprise.last"
    private var seen: [Template] {
        get { (UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? []).compactMap(Template.init) }
        set { UserDefaults.standard.set(newValue.suffix(12).map(\.rawValue), forKey: Self.seenKey) }
    }
    private var visible = false
    /// Made ahead of time, and nobody has seen it yet.
    private var waiting = false

    /// The mood someone asked for. Nothing means the photos decide.
    private(set) var asked: Surprise.Mood?
    /// The mood of the video shown, for this week's photos.
    private(set) var mood = Surprise.Mood.calm
    /// The week's good photos, so another mood doesn't look through them all again.
    private var good: [Looked] = []
    private var moment: Surprise.Moment?

    func feel(_ next: Surprise.Mood?) {
        guard week, next != asked, let moment else { return }
        asked = next
        run { [self] in
            note = "Choosing photos…"
            guard try await fill(moment) else { step = .nothing; return }
            try await render()
        }
    }

    private func pick() {
        if week, fromLibrary {
            let styles = mood.styles(wide: wide)
            template = Surprise.next(styles.isEmpty ? Surprise.styles(items.count, wide: true) : styles, seen: seen)
            return
        }
        let dates = items.compactMap(\.taken), first = dates.first
        let oneDay = first.map { first in dates.count == items.count && dates.allSatisfy { Calendar.current.isDate($0, inSameDayAs: first) } } ?? false
        template = Surprise.next(Surprise.styles(items.count, people: items.contains(where: \.hasPeople), oneDay: oneDay, wide: wide), seen: seen)
    }

    /// Called when the page opens. The video was made after the last visit, so it plays at once.
    /// It never asks for photos by itself.
    func open() {
        visible = true
        if step == .ready { show() } else if step != .working, week || Self.allowed { start() } else if step == .denied { step = .welcome }
    }

    private func show() {
        if waiting {
            waiting = false
            seen.append(template)
            if let first = shown.first, !week { UserDefaults.standard.set(first, forKey: Self.lastKey) }
        }
        player.play()
    }

    /// Called when the page closes. It makes the next video right away, ready for the next visit.
    func close() {
        visible = false
        player.pause()
        if week {
            work?.cancel()
            stop()
            replace([], ranks: [:])
            (step, shown, asked, good, moment) = (.welcome, [], nil, [], nil)
            return
        }
        // Photos someone chose stay, in a new style.
        if step == .ready, !fromLibrary { run { [self] in pick(); try await render() } }
        else if step == .ready || step == .welcome, Self.allowed { surprise() }
    }

    /// Gets a video ready after the app opens, for people who have used Surprise before.
    func prepare() {
        if step == .welcome, !visible, Self.allowed, UserDefaults.standard.string(forKey: Self.lastKey) != nil { surprise() }
    }

    /// A few of this week's photos, only once LineCut may see them.
    private(set) var recent: [UIImage] = []

    func peek() async {
        guard Self.allowed, recent.isEmpty else { return }
        let hidden = hidden
        let ids = await Task.detached { Surprise.week(Self.photos(), hidden: hidden)?.photos.map(\.id) ?? [] }.value
        let few = stride(from: 0, to: Double(ids.count), by: max(1, Double(ids.count) / 5)).prefix(5).map { ids[Int($0)] }
        var assets: [String: PHAsset] = [:], found: [UIImage] = []
        PHAsset.fetchAssets(withLocalIdentifiers: few, options: nil).enumerateObjects { asset, _, _ in assets[asset.localIdentifier] = asset }
        for id in few { if let asset = assets[id], let image = await Self.image(asset, side: 240) { found.append(image) } }
        recent = found
    }

    func start() { if week { makeWeek() } else { surprise() } }

    private func mayLook() async -> Bool {
        note = "Looking through your photos…"
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        return status == .authorized || status == .limited
    }

    private func makeWeek() {
        run { [self] in
            guard await mayLook() else { step = .denied; return }
            let hidden = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? []) // Surprise may have hidden some since
            guard let week = await Task.detached(operation: { Surprise.week(Self.photos(), hidden: hidden) }).value, try await load(week) else { step = .nothing; return }
            try await render()
        }
    }

    func surprise() {
        run { [self] in
            guard await mayLook() else { step = .denied; return }
            if at + 1 >= moments.count {
                let hidden = hidden
                let last = UserDefaults.standard.string(forKey: Self.lastKey)
                moments = await Task.detached { Surprise.following(last, in: Surprise.moments(Self.photos(), hidden: hidden)) }.value
                at = -1
            }
            while at + 1 < moments.count {
                try Task.checkCancellation()
                at += 1
                if try await load(moments[at]) { try await render(); return }
            }
            step = .nothing
        }
    }

    /// Never shows this day's photos again, and moves on.
    func hide() {
        hidden.formUnion(shown)
        (moments, at, recent) = ([], -1, [])
        surprise()
    }

    func showHidden() { hidden = []; moments = []; at = -1; if step == .nothing { surprise() } }

    func use(_ picks: [PhotosPickerItem]) {
        run { [self] in
            note = "Getting your photos ready…"
            var found: [TemplateItem] = [], why: (any Error)?
            for pick in picks {
                if Task.isCancelled { break }
                do { found.append(try await TemplateItem.load(pick)) } catch { why = why ?? error }
            }
            guard !Task.isCancelled, !found.isEmpty else {
                found.forEach { $0.remove() }
                try Task.checkCancellation()
                (trouble, step) = (PickTrouble.why(picks.count, why), .failed)
                return
            }
            replace(found, ranks: [:])
            (title, shown) = ("Good times", [])
            detail = "you chose"
            pick()
            try await render()
        }
    }

    func change(to next: Template) {
        template = next
        run { [self] in try await render() }
    }

    private(set) var wide = false

    func turn(_ wide: Bool) {
        guard wide != self.wide else { return }
        self.wide = wide
        if wide, !template.suitsWide { pick() }
        run { [self] in try await render() }
    }

    /// Hands the photos over. The page starts fresh next time.
    func order() -> TemplateOrder {
        let order = composed
        let used = Set(order.items.map(\.id))
        items.filter { !used.contains($0.id) }.forEach { $0.remove() }
        items = []
        work?.cancel()
        stop()
        step = .welcome
        return order
    }

    var shownItems: [TemplateItem] { composed.items }

    /// The best ones the style has room for, in the order they were taken.
    private var composed: TemplateOrder {
        var texts = Surprise.texts(template, title: title)
        let room = template.room(texts)
        func rank(_ item: TemplateItem) -> Double { (ranks[item.id] ?? 0) + (template == .peopleFirst && item.hasPeople ? 10 : 0) }
        let best = Set(items.enumerated().sorted { (rank($0.element), -$0.offset) > (rank($1.element), -$1.offset) }.prefix(room).map(\.element.id))
        let chosen = items.filter { best.contains($0.id) }
        if template == .oneDay { texts = [title] + TemplateItem.times(chosen, places: room) }
        return TemplateOrder(template: template, texts: texts, items: chosen, sound: false, title: title, wide: wide)
    }

    private func run(_ job: @escaping @MainActor () async throws -> Void) {
        let before = work
        before?.cancel()
        player.pause()
        (trouble, step) = (nil, .working)
        work = Task {
            await before?.value
            guard !Task.isCancelled else { return }
            do { try await job() } catch { if !Task.isCancelled { step = .failed } }
        }
    }

    private func replace(_ found: [TemplateItem], ranks: [UUID: Double]) {
        items.forEach { $0.remove() }
        (items, self.ranks) = (found, ranks)
    }

    private func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    private func render() async throws {
        note = "Making your video…"
        let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
            let project = try await Library.assemble(composed, in: home, preview: true)
            let movie = try await previewMovie(project, folder: home)
            try Task.checkCancellation()
            stop()
            folder = home
            player.isMuted = true
            looper = AVPlayerLooper(player: player, templateItem: movie.item())
            step = .ready
            waiting = true
            if visible { show() }
        } catch {
            try? FileManager.default.removeItem(at: home)
            throw error
        }
    }

    // MARK: The library

    /// Screenshots never make a good memory.
    nonisolated private static func photos() -> [Surprise.Photo] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND NOT ((mediaSubtypes & %d) != 0)", PHAssetMediaType.image.rawValue, PHAssetMediaSubtype.photoScreenshot.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeAssetSourceTypes = [.typeUserLibrary]
        options.fetchLimit = 6000
        var found: [Surprise.Photo] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            if let date = asset.creationDate { found.append(Surprise.Photo(id: asset.localIdentifier, date: date, favorite: asset.isFavorite)) }
        }
        return found
    }

    /// Opens a day's best photos. False when too few of them are any good.
    private func load(_ moment: Surprise.Moment) async throws -> Bool {
        // Looking closely takes time, so a busy day is sampled evenly.
        let all = moment.photos, step = max(1, Double(all.count) / 30)
        let sample = stride(from: 0, to: Double(all.count), by: step).map { all[Int($0)] }
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: sample.map(\.id), options: nil).enumerateObjects { asset, _, _ in assets[asset.localIdentifier] = asset }
        var seen: [Looked] = []
        for photo in sample {
            try Task.checkCancellation()
            guard let asset = assets[photo.id], let small = await Self.image(asset, side: 448), let look = await Self.look(small, id: photo.id, favorite: photo.favorite, feeling: week) else { continue }
            seen.append(look)
        }
        good = Self.withoutLookalikes(seen)
        return try await fill(moment)
    }

    /// Opens the best of the good photos, the ones that suit the mood first.
    private func fill(_ moment: Surprise.Moment) async throws -> Bool {
        self.moment = moment
        if week { mood = asked ?? Surprise.Mood.shared(good.map(\.fits)) }
        // A mood someone asked for leaves out what doesn't fit it, if enough does.
        let best = asked?.fitting(good) { $0.fits } ?? good
        let scores = Dictionary(uniqueKeysWithValues: best.map { ($0.id, $0.score + (week ? $0.fits[mood, default: 0] : 0)) })
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: best.map(\.id), options: nil).enumerateObjects { asset, _, _ in assets[asset.localIdentifier] = asset }
        var found: [TemplateItem] = [], ranks: [UUID: Double] = [:]
        for id in Surprise.choose(best.map(\.id), scores: scores) {
            if Task.isCancelled { found.forEach { $0.remove() }; throw CancellationError() }
            guard let asset = assets[id], let whole = await Self.image(asset, side: 1920), var item = await Self.item(whole) else { continue }
            item.taken = asset.creationDate
            found.append(item)
            ranks[item.id] = scores[id]
        }
        guard found.count >= Surprise.fewest else { found.forEach { $0.remove() }; return false }
        replace(found, ranks: ranks)
        (title, shown) = (moment.title, moment.photos.map(\.id))
        let thisYear = Calendar.current.isDate(moment.start, equalTo: .now, toGranularity: .year)
        let days = Calendar.current.isDate(moment.start, inSameDayAs: moment.end) ? moment.start.formatted(thisYear ? .dateTime.month(.wide).day() : .dateTime.month(.wide).day().year())
            : (moment.start..<moment.end).formatted(thisYear ? .interval.month(.wide).day() : .interval.month(.wide).day().year())
        detail = "from \(days)"
        pick()
        return true
    }

    nonisolated private static func image(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        // One answer, and photos kept in iCloud are fetched from there.
        (options.deliveryMode, options.resizeMode, options.isNetworkAccessAllowed) = (.highQualityFormat, .fast, true)
        return await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: options) { image, _ in done.resume(returning: image) }
        }
    }

    nonisolated private static func item(_ image: UIImage) async -> TemplateItem? {
        let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
        guard let data = image.jpegData(compressionQuality: 0.92), (try? data.write(to: place)) != nil else { return nil }
        guard let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 300, height: 300 * image.size.height / max(1, image.size.width))) else { try? FileManager.default.removeItem(at: place); return nil }
        return TemplateItem(url: place, isPhoto: true, picture: small, hasPeople: small.cgImage.flatMap(Still.faces) != nil)
    }

    private struct Looked { var id: String, score: Double, print: FeaturePrintObservation?, fits: [Surprise.Mood: Double] = [:] }

    /// How good a photo is, or nothing for receipts, notes and the like.
    nonisolated private static func look(_ image: UIImage, id: String, favorite: Bool, feeling: Bool) async -> Looked? {
        guard let picture = image.cgImage else { return nil }
        let beauty = try? await CalculateImageAestheticsScoresRequest().perform(on: picture)
        if let beauty, beauty.isUtility, !favorite { return nil }
        let print = try? await GenerateImageFeaturePrintRequest().perform(on: picture)
        var fits: [Surprise.Mood: Double] = [:]
        if feeling {
            let seen = (try? await ClassifyImageRequest().perform(on: picture)) ?? []
            let things = Dictionary(seen.map { ($0.identifier, Double($0.confidence)) }, uniquingKeysWith: max), people = Still.faces(picture) != nil
            for mood in Surprise.Mood.allCases { fits[mood] = mood.fit(things, people: people) }
        }
        return Looked(id: id, score: Double(beauty?.overallScore ?? 0) + (favorite ? 0.5 : 0), print: print, fits: fits)
    }

    /// Closer than this, two photos show the same thing.
    nonisolated private static let same = 0.35

    /// The best one of each set of near copies.
    nonisolated private static func withoutLookalikes(_ all: [Looked]) -> [Looked] {
        var kept: [Looked] = []
        for one in all.sorted(by: { $0.score > $1.score }) {
            let copy = kept.contains { other in
                guard let a = one.print, let b = other.print, let distance = try? a.distance(to: b) else { return false }
                return distance < same
            }
            if !copy { kept.append(one) }
        }
        let ids = Set(kept.map(\.id))
        return all.filter { ids.contains($0.id) }
    }
}

/// Surprise: a page on a Mac, the whole screen on an iPhone.
struct SurpriseView: View {
    @Bindable var maker: SurpriseMaker
    var close: (() -> Void)?
    /// Makes the project, then opens it or saves it to Photos.
    let finish: (TemplateOrder, _ save: Bool) -> Void
    @Environment(Library.self) private var library
    @State private var choosing = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var styling = false
    @State private var hiding = false
    /// The video stands still, after a tap or a visit to another app.
    @State private var isPaused = false
    @AppStorage(Appearance.key) private var look = Appearance.light
    @Environment(\.around) private var around
    @Environment(\.dynamicTypeSize) private var textSize

    private var showsVideo: Bool { maker.showsVideo }
    private var busy: Bool { maker.step == .working }

    var body: some View {
        Group { if onMac { page } else { phone } }
            .onAppear { maker.open(); isPaused = maker.player.rate == 0 }
            .onChange(of: maker.step) { isPaused = maker.player.rate == 0 }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayer.rateDidChangeNotification, object: maker.player).receive(on: RunLoop.main)) { _ in isPaused = maker.player.rate == 0 }
            .focusedSceneValue(\.surprise, onMac && maker.step == .ready && !choosing && !styling && !hiding && !library.isWorking ? SurpriseActions(
                save: { finish(maker.order(), true) }, edit: { finish(maker.order(), false) }, style: { styling = true }, photos: { choosing = true }, turn: { maker.turn(!maker.wide) },
                play: { playOrPause() }, again: maker.fromLibrary && !maker.week ? { maker.surprise() } : nil) : nil)
            .onDisappear { maker.close() }
            .photosPicker(isPresented: $choosing, selection: $picks, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
            .onChange(of: picks) { _, now in if !now.isEmpty { maker.use(now); picks = [] } }
            .sheet(isPresented: $styling) { StylePicker(now: maker.template, wide: maker.wide) { maker.change(to: $0) } }
            .popup { $0.alert("Don't show these photos again?", isPresented: $hiding) {
                Button("Don't show", role: .destructive) { maker.hide() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Surprise skips every photo \(maker.detail). They stay in Photos.") } }
    }

    // MARK: iPhone

    private var phone: some View {
        ZStack {
            if showsVideo, textSize.isAccessibilitySize {
                // Large words need the room, so the video scrolls with them.
                Color.black.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        HStack { round("xmark", "Close") { close?() }; Spacer(); Menu { more } label: { roundLabel("ellipsis") }.accessibilityLabel("More").disabled(busy) }
                        Text(maker.title).font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                        video.clipShape(.rect(cornerRadius: 16)).frame(maxHeight: 380)
                        controls
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20)
                }
                .environment(\.colorScheme, .dark)
            } else if showsVideo {
                Color.black.ignoresSafeArea()
                Group {
                    if maker.wide { picture.frame(maxHeight: .infinity).padding(.bottom, 210) }
                    // Its title sits at the very top, where the buttons would cover it.
                    else if maker.template == .photoDump { picture.clipShape(.rect(cornerRadius: 16)).frame(maxHeight: .infinity).padding(.top, 54).padding(.bottom, 268) }
                    // As tall as the whole screen, or a small iPhone would leave a black strip on both sides.
                    else { picture.frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea(edges: .top) }
                }
                .accessibilityHidden(true)
                // Keeps the title clear of a bright sky.
                LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 170).frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea().allowsHitTesting(false)
                VStack(spacing: 0) {
                    HStack {
                        round("xmark", "Close") { close?() }
                        Spacer()
                        // Some videos have words of their own right below, often the same ones.
                        Text(maker.title).font(.headline).foregroundStyle(.white).shadow(radius: 4).lineLimit(1).minimumScaleFactor(0.7).opacity(maker.template.startsAtTop && !maker.wide ? 0 : 1)
                        Spacer()
                        Menu { more } label: { roundLabel("ellipsis") }.accessibilityLabel("More").disabled(busy)
                    }
                    // The video for VoiceOver. In its full size it would lie over the choices, and a finger there would only find the video.
                    spoken(Color.clear.allowsHitTesting(false))
                    controls
                }
                .padding(.horizontal, 20).padding(.bottom, 8)
                .accessibilityElement(children: .contain).accessibilitySortPriority(1)
                .environment(\.colorScheme, .dark)
            } else {
                VStack(spacing: 0) {
                    HStack { Spacer(); Button { close?() } label: { Label("Close", systemImage: "xmark").labelStyle(.iconOnly).font(.body.weight(.semibold)).foregroundStyle(Color.ink).frame(width: 44, height: 44).gloss(false, in: .circle).contentShape(.circle) } }
                        .padding(.horizontal, 20)
                    message.frame(maxHeight: .infinity)
                }
                .backdrop()
            }
        }
        // The clock and a question show on the video too.
        .preferredColorScheme(showsVideo ? .dark : look.scheme ?? around)
    }

    private func round(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { roundLabel(symbol) }.accessibilityLabel(label)
    }
    private func roundLabel(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: .circle).contentShape(.circle)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Text(facts).font(.subheadline).foregroundStyle(.white).shadow(color: .black, radius: 3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            moods
            shapes
            saveButton
            if textSize.isAccessibilitySize { editButton; styleButton } else { HStack(spacing: 10) { editButton; styleButton } }
            if maker.fromLibrary, !maker.week {
                Button { maker.surprise() } label: { Label("Surprise me again", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                    .quietButton().disabled(busy)
            }
        }
        .padding(.top, 50)
        .background { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.75), location: 0.3), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom).padding(.horizontal, -20).padding(.bottom, -60).allowsHitTesting(false) }
    }

    // MARK: Mac

    private var page: some View {
        ScrollView {
            if showsVideo {
                Group {
                    if maker.wide {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 32) { screen(480); about.frame(width: 360) }
                            VStack(spacing: 28) { screen(520); about.frame(width: 520) }
                        }
                    } else { HStack(spacing: 36) { screen(300); about.frame(maxWidth: 440) } }
                }
                .padding(28).background(Color.surface, in: .rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }
                .padding(20).frame(maxWidth: .infinity)
            } else { message.frame(maxWidth: .infinity).padding(.top, 20) }
        }
    }

    private func screen(_ width: CGFloat) -> some View {
        VStack(spacing: 14) { video.clipShape(.rect(cornerRadius: 14)); shapes.frame(maxWidth: 300) }.frame(width: width)
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(maker.week ? "FROM THIS WEEK" : "MADE FOR YOU").font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(Color.brass)
            Text(maker.title).font(.display(.largeTitle)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Text(facts).foregroundStyle(Color.muted)
            HStack(spacing: 8) {
                ForEach(maker.shownItems) { Image(uiImage: $0.picture).resizable().scaledToFill().frame(width: 46, height: 58).clipShape(.rect(cornerRadius: 8)) }
            }
            .accessibilityHidden(true)
            moods
            saveButton.padding(.top, 6)
            HStack(spacing: 10) { editButton; styleButton }
            HStack {
                if maker.fromLibrary, !maker.week {
                    Button { maker.surprise() } label: { Label("Surprise me again", systemImage: "arrow.clockwise").padding(.vertical, 8).contentShape(.rect) }.keyTag("⌥⌘N", .corner).disabled(busy)
                    Spacer()
                    Button { hiding = true } label: { Label("Don't show these again", systemImage: "eye.slash").padding(.vertical, 8).contentShape(.rect) }.disabled(busy)
                } else {
                    Button { choosing = true } label: { Label("Choose other photos", systemImage: "photo").padding(.vertical, 8).contentShape(.rect) }.keyTag("⌥⌘P", .corner).disabled(busy)
                }
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(Color.brass).quietButton()
        }
    }

    // MARK: Shared

    /// Auto goes by what is in the photos.
    @ViewBuilder private var moods: some View {
        if maker.week, maker.fromLibrary {
            Picker("Mood", selection: Binding { maker.asked } set: { maker.feel($0) }) {
                Text("Auto").tag(Surprise.Mood?.none)
                ForEach(Surprise.Mood.allCases) { Text($0.title).tag(Optional($0)) }
            }
            .pickerStyle(.segmented).labelsHidden().disabled(busy)
        }
    }

    private var shapes: some View {
        Picker("Shape", selection: Binding { maker.wide } set: { maker.turn($0) }) {
            Text("Tall 9:16").tag(false)
            Text("Wide 16:9").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().keyTag("⌥⌘R", .corner).disabled(busy)
    }

    private var facts: String { maker.facts + ", \(maker.seconds) seconds, \(maker.template.title) style" + (maker.week && maker.fromLibrary ? ", \(maker.mood.rawValue) mood" : "") }

    private var video: some View { spoken(picture) }

    /// While the video is being made there is nothing to play, so it is only a note then.
    @ViewBuilder private func spoken(_ view: some View) -> some View {
        let one = view.accessibilityElement(children: .ignore)
        if busy { one.accessibilityLabel(maker.note).accessibilityAddTraits(.updatesFrequently) }
        else { one.accessibilityLabel("Your video, \(maker.title)").accessibilityValue(isPaused ? "Paused" : "Playing").accessibilityAddTraits(.startsMediaSession).accessibilityAction { playOrPause() } }
    }

    private func playOrPause() {
        guard maker.step == .ready else { return }
        if maker.player.rate == 0 { maker.player.play() } else { maker.player.pause() }
    }

    private var picture: some View {
        Color.black.aspectRatio(maker.wide ? 16 / 9 : 9 / 16, contentMode: .fit)
            .overlay { if let first = maker.items.first { Image(uiImage: first.picture).resizable().scaledToFill().blur(radius: 18).opacity(0.7) } }
            .overlay { if maker.step == .ready { SurpriseScreen(player: maker.player) } }
            .overlay {
                if maker.step == .ready, isPaused {
                    Image(systemName: "play.fill").font(.title2).dynamicTypeSize(...DynamicTypeSize.xLarge).foregroundStyle(.white).frame(width: 60, height: 60)
                        .background(.black.opacity(0.5), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1) }
                }
            }
            .overlay { if busy { VStack(spacing: 14) { ProgressView().controlSize(.large); Text(maker.note).font(.subheadline.weight(.medium)) }.tint(.white).foregroundStyle(.white).padding(20).background(.black.opacity(0.5), in: .rect(cornerRadius: 16)) } }
            .clipped().contentShape(.rect)
            .onTapGesture { playOrPause() }
    }

    private var saveButton: some View {
        Button { finish(maker.order(), true) } label: { Label("Save video", systemImage: "square.and.arrow.down").font(.headline).frame(maxWidth: .infinity, minHeight: 30) }
            .mainButton().keyTag("⌘S").disabled(busy || library.isWorking)
    }
    private var editButton: some View {
        Button { finish(maker.order(), false) } label: { Label("Edit", systemImage: "pencil").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 26) }
            .plainButton().keyTag("⌘↩", .corner).disabled(busy || library.isWorking).help("Open it in the editor")
    }
    private var styleButton: some View {
        Button { styling = true } label: { Label("Another style", systemImage: "play.rectangle.on.rectangle").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 26) }
            .plainButton().keyTag("⌥⌘K", .corner).disabled(busy).help("Choose a different template")
    }

    @ViewBuilder private var more: some View {
        if maker.fromLibrary, !maker.week { Button("Don't show these photos again", systemImage: "eye.slash") { hiding = true } }
        Button("Choose photos myself", systemImage: "photo.on.rectangle") { choosing = true }
        if !maker.week, !maker.hidden.isEmpty { Button("Show hidden photos again", systemImage: "eye") { maker.showHidden() } }
    }

    private var message: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            switch maker.step {
            case .working: LivelyBeaver(act: .searching, height: 130); words(maker.note, "")
            case .nothing:
                words(maker.week ? "Not enough photos this week" : "No surprise yet", maker.isLimited ? "LineCut can only see the photos you shared, and it needs at least three from one day. Share more in Settings, or choose some here." : maker.week ? "It needs at least three good ones. You can also choose some yourself." : "It needs at least three good photos from the same day. You can also choose some yourself.")
            case .denied: words("LineCut can't see your photos", "Turn on Photos for LineCut in Settings, or choose just the ones you want to use.")
            case .failed:
                if let trouble = maker.trouble { words("Those photos couldn't be opened", trouble) }
                else { words("That video didn't work", "Your photos are fine. Try again, or choose different ones.") }
            default:
                fan
                words("Let LineCut surprise you", "It finds photos from one day or weekend and makes a short video.")
                VStack(alignment: .leading, spacing: 18) {
                    point("lock", "Stays on this \(thisDevice)", "Your photos are never uploaded.")
                    point("eye.slash", "You stay in control", "Hide any day's photos for good.")
                    point("photo.on.rectangle", "Share all or just some", "It works with only the photos you allow.")
                }
                .padding(.top, 26)
            }
            Spacer(minLength: 24)
            if !busy { actions }
        }
        .frame(maxWidth: 420).padding(.horizontal, 24).padding(.bottom, 16)
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 6) {
            switch maker.step {
            case .welcome: main("Continue") { maker.start() }
            case .failed: main("Try again") { maker.start() }
            case .denied: main("Choose photos myself") { choosing = true }
            default: main("Choose photos myself") { choosing = true }
            }
            if maker.step == .denied || (maker.step == .nothing && maker.isLimited), let url = URL(string: UIApplication.openSettingsURLString) { Link(destination: url) { quiet("Open Settings") } }
            else if maker.step == .nothing, !maker.week, !maker.hidden.isEmpty { Button { maker.showHidden() } label: { quiet("Show hidden photos again") }.quietButton() }
            else if maker.step != .nothing { Button { choosing = true } label: { quiet("Choose photos myself") }.quietButton() }
            if maker.step == .welcome, !SurpriseMaker.allowed { Text("Next, your \(thisDevice) asks for access to Photos.").font(.footnote).foregroundStyle(Color.muted) }
        }
    }

    private func main(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 32) }.mainButton()
    }
    private func quiet(_ title: String) -> some View { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass).frame(minHeight: 44).padding(.horizontal, 12).contentShape(.rect) }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.display(.title)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            if !text.isEmpty { Text(text).foregroundStyle(Color.muted) }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 22)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.brass).frame(minWidth: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline).foregroundStyle(Color.ink); Text(text).font(.subheadline).foregroundStyle(Color.muted) }
        }
        .accessibilityElement(children: .combine)
    }

    private var fan: some View { SampleFan().frame(height: 190) }
}

/// Three sample photos as prints, where someone's own photos would be.
struct SampleFan: View {
    var size = 1.0
    var body: some View {
        ZStack {
            print(.slowBurn).rotationEffect(.degrees(-12)).offset(x: -78 * size, y: 8 * size)
            print(.breathe).rotationEffect(.degrees(12)).offset(x: 78 * size, y: 8 * size)
            print(.goldenHour)
        }
        .accessibilityHidden(true)
    }
    private func print(_ template: Template) -> some View {
        Color.stage.frame(width: 112 * size, height: 150 * size).overlay { if let image = TemplatePreview.picture(template) { Image(uiImage: image).resizable().scaledToFill() } }
            .clipShape(.rect(cornerRadius: 8 * size)).padding(5 * size).background(.white, in: .rect(cornerRadius: 12 * size)).shadow(color: .black.opacity(0.18), radius: 8 * size, y: 4 * size)
    }
}

/// Every template style, for the photos already here.
private struct StylePicker: View {
    let now: Template
    let wide: Bool
    let choose: (Template) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    section("With several photos") { $0.move == nil && $0 != .quote && $0 != .product && (!wide || $0.suitsWide) }
                    if wide { Text("These styles fit a wide video. Choose Tall to see them all.").font(.subheadline).foregroundStyle(Color.muted) }
                    else { section("With your best photo") { $0.move != nil || $0 == .quote } }
                }
                .padding(20)
            }
            .backdrop().navigationTitle("Another style").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() }.keyboardShortcut(.cancelAction) } }
        }
        .presentationDragIndicator(.visible)
    }

    private func section(_ title: String, _ holds: (Template) -> Bool) -> some View {
        // Three to a row leaves very large text room for four letters, so there each name stands beside its picture.
        let roomy = textSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.display(.title3)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [roomy ? GridItem(.flexible()) : GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 14) {
                ForEach(Template.allCases.filter(holds)) { template in
                    Button { dismiss(); if template != now { choose(template) } } label: {
                        let card = roomy ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        card {
                            Color.stage.aspectRatio(9 / 14, contentMode: .fit).frame(maxWidth: roomy ? 84 : nil)
                                .overlay { if let image = TemplatePreview.picture(template) { Image(uiImage: image).resizable().scaledToFill() } }
                                .clipShape(.rect(cornerRadius: 12))
                                .overlay { if template == now { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.brass, lineWidth: 3) } }
                            Text(template.title).font(.subheadline.weight(.medium)).foregroundStyle(Color.ink).multilineTextAlignment(.leading).fewLines(1).minimumScaleFactor(0.8)
                            if roomy { Spacer(minLength: 0) }
                        }
                        .contentShape(.rect)
                    }
                    .quietButton(12).accessibilityAddTraits(template == now ? .isSelected : [])
                }
            }
        }
    }
}

private struct SurpriseScreen: UIViewRepresentable {
    let player: AVPlayer
    final class Screen: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self } }
    func makeUIView(context: Context) -> Screen {
        let screen = Screen()
        (screen.layer as? AVPlayerLayer)?.player = player
        (screen.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        return screen
    }
    func updateUIView(_ screen: Screen, context: Context) {}
}

