import AVFoundation
import AVKit
import KeelCore
import PhotosUI
import SwiftUI

/// A photo handed over by Photos.
struct PickedPhoto: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedPhoto(url: copy)
        }
    }
}

extension PhotosPickerItem {
    /// A Live Photo offers both, and counts as a photo.
    var isPhoto: Bool { supportedContentTypes.contains { $0.conforms(to: .image) || $0.conforms(to: .livePhoto) } }
}

/// One photo or video chosen for a template, copied and ready.
struct TemplateItem: Identifiable, Sendable {
    let id = UUID()
    var url: URL
    let isPhoto: Bool
    var picture: UIImage
    var length = 0.0
    /// The untouched photo, once something has been done to it.
    var original: URL?
    var fixes: Set<PhotoFix> = []
    var canColorize = false
    var hasPeople = false
    var taken: Date?

    /// When each place's photo was taken. Fewer photos come round again.
    static func times(_ items: [TemplateItem], places: Int) -> [String] {
        let used = items.prefix(places)
        guard !used.isEmpty else { return [] }
        return (0..<places).map { used[$0 % used.count].taken?.formatted(date: .omitted, time: .shortened) ?? "" }
    }

    /// The time a camera wrote in the photo.
    private static func taken(_ url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any], let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let reader = DateFormatter()
        (reader.locale, reader.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy:MM:dd HH:mm:ss")
        return reader.date(from: text)
    }

    func remove() { for file in [url, original].compactMap({ $0 }) { try? FileManager.default.removeItem(at: file) } }

    /// The same photo with exactly these fixes, always made from the untouched one.
    func fixed(_ fixes: Set<PhotoFix>) async throws -> TemplateItem {
        let source = original ?? url
        var out = self
        (out.fixes, out.original, out.url) = (fixes, fixes.isEmpty ? nil : source, source)
        guard let whole = await Task.detached(operation: { Still.picture(source) }).value else { throw MediaError.unreadable }
        var shown = whole
        if !fixes.isEmpty {
            shown = try await PhotoFix.apply(fixes, to: whole)
            let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
            guard let data = UIImage(cgImage: shown).jpegData(compressionQuality: 0.95) else { throw MediaError.unreadable }
            try data.write(to: place)
            out.url = place
        }
        if let small = await UIImage(cgImage: shown).byPreparingThumbnail(ofSize: CGSize(width: 300, height: 300 * CGFloat(shown.height) / CGFloat(shown.width))) { out.picture = small }
        return out
    }

    static func load(_ item: PhotosPickerItem) async throws -> TemplateItem {
        if item.isPhoto {
            let photo = try await item.handed(PickedPhoto.self)
            guard let small = await UIImage(contentsOfFile: photo.url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 300, height: 300)) else { try? FileManager.default.removeItem(at: photo.url); throw MediaError.unreadable }
            var item = TemplateItem(url: photo.url, isPhoto: true, picture: small)
            if let whole = await Task.detached(operation: { Still.picture(photo.url) }).value { item.canColorize = await PhotoFix.canColorize(whole) }
            item.hasPeople = small.cgImage.flatMap(Still.faces) != nil
            item.taken = taken(photo.url)
            return item
        }
        let url = try await PickedVideo.load(item)()
        let asset = AVURLAsset(url: url), maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 300, height: 300)
        guard let info = try? await Media.info(asset), let frame = try? await maker.image(at: CMTime(seconds: info.duration / 2, preferredTimescale: 600)).image else { try? FileManager.default.removeItem(at: url); throw MediaError.unreadable }
        let made = try? await asset.load(.creationDate)
        return TemplateItem(url: url, isPhoto: false, picture: UIImage(cgImage: frame), length: info.duration, hasPeople: Still.faces(frame) != nil, taken: try? await made?.load(.dateValue))
    }
}

/// Which template to open. None shows them all.
struct TemplateChoice: Identifiable { let id = UUID(); var template: Template? }

struct TemplateOrder { var template: Template; var texts: [String]; var items: [TemplateItem]; var sound: Bool; var title: String? = nil; var wide = false; var grain = false; var light = false; var tune: Tune? = nil }

struct TemplatesSheet: View {
    /// Makes the project, then opens it or saves it to Photos.
    let make: (TemplateOrder, _ save: Bool) -> Void
    /// Photos and words are being put into a template.
    @Binding private var filling: Bool
    /// Leaves for Home, whatever page lies behind.
    let home: () -> Void
    @State private var maker = SurpriseMaker(week: true)
    private enum Step: Hashable { case week, look(Template, [Template]), fill(Template, [PhotosPickerItem]) }
    @State private var path: [Step]
    @State private var group = Group.all
    @State private var search = ""
    @State private var searching = false
    private var saved = SavedTemplates()
    private var found: [Template] { Template.allCases.filter { search.isEmpty ? (group == .saved ? saved.has($0) : group.holds($0)) : $0.matches(search) } }
    @AppStorage(Appearance.key) private var look = Appearance.light
    @Environment(\.around) private var around
    @Environment(\.dynamicTypeSize) private var textSize

    init(first: Template?, filling: Binding<Bool> = .constant(false), home: @escaping () -> Void, make: @escaping (TemplateOrder, _ save: Bool) -> Void) {
        self.make = make
        self.home = home
        _filling = filling
        _path = State(initialValue: first.map { [.look($0, Template.allCases)] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if onMac { masthead }
                    if search.isEmpty {
                        if group == .all { weekCard; hero(.recap) }
                        if !onMac || group != .saved { pills }
                    }
                    if search.isEmpty, group == .all {
                        showcase
                        Text("Start with a template").font(.display(.title2)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader).padding(.top, 10)
                        grid(found.filter { $0 != .recap && !Template.newest.contains($0) }, among: found)
                    } else { grid(found) }
                    if found.isEmpty { nothing.frame(maxWidth: .infinity) }
                    Label("Free, no watermark, and made on this \(thisDevice).", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted)
                }
                .padding(20).readable(1040)
            }
            .backdrop()
            .searchable(text: $search, isPresented: $searching, prompt: "Birthday, recap, beat")
            // The words of the page would show through the field.
            .scrollEdgeEffectStyle(searching && !onMac ? .hard : .automatic, for: .bottom)
            // A button until it is wanted, so the pictures stay clear.
            .searchToolbarBehavior(onMac ? .automatic : .minimize)
            .navigationTitle(onMac ? "" : "Templates")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(action: home) { Image(systemName: Workspace.home.icon) }.keyboardShortcut(path.isEmpty ? .cancelAction : nil).accessibilityLabel("Home").help("Home (Esc)") }
                ToolbarItem(placement: .primaryAction) { LookButton(bare: true) }
                // By itself it sits at the foot of an iPhone, over the pictures and the filters.
                if !onMac { DefaultToolbarItem(kind: .search, placement: .topBarTrailing) }
            }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .week:
                    SurpriseView(maker: maker, close: { path = [] }, finish: make).backdrop()
                        .navigationTitle(onMac ? "From this week" : "").navigationBarTitleDisplayMode(.inline).toolbar(onMac ? .automatic : .hidden, for: .navigationBar)
                case .look(let template, let all): TemplateViewer(first: template, all: all) { path.append(.fill($0, $1)) }
                case .fill(let template, let picks): TemplatePage(template: template, first: picks) { make($0, false) }
                }
            }
        }
        // An open page doesn't follow the window when the look changes.
        .preferredColorScheme(!onMac && path.last == .week && maker.showsVideo ? .dark : look.scheme ?? around)
        // Nothing over a template but its own controls.
        .statusBarHidden(isLooking)
        .task { await maker.peek() }
        .onChange(of: isFilling, initial: true) { _, now in filling = now }
        .onDisappear { filling = false }
    }

    @ViewBuilder private var nothing: some View {
        if search.isEmpty { ContentUnavailableView("No favorites yet", systemImage: "heart", description: Text("Open a template and \(onMac ? "click" : "tap") the heart to keep it here.")) }
        else { ContentUnavailableView { Label("No template for “\(search)”", systemImage: "magnifyingglass") } description: { Text("Try birthday, recap or beat.") } actions: { Button("Show all templates") { search = "" }.plainButton() } }
    }
    private var isFilling: Bool { if case .fill = path.last { true } else { false } }
    private var isLooking: Bool { if case .look = path.last { true } else { false } }

    /// The quickest start: this week's photos, already chosen.
    private var weekCard: some View {
        Button { path.append(.week) } label: {
            let wide = onMac && !textSize.isAccessibilitySize
            let layout = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            layout {
                HStack(spacing: 14) {
                    Image(systemName: "sun.horizon").font(.title3).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(Color.brass).frame(width: 48, height: 48).overlay { Circle().strokeBorder(Color.brass, lineWidth: 1) }.accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("From this week").font(.display(wide ? .title : .title3)).foregroundStyle(Color.ink)
                        Text("A video from your latest photos").font(.subheadline).foregroundStyle(Color.muted)
                    }
                }
                if wide { Spacer(minLength: 0); Rectangle().fill(Color.hairline).frame(width: 1, height: 100) }
                if !maker.recent.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(maker.recent, id: \.self) { image in
                            Color.stage.frame(maxWidth: wide ? 84 : .infinity).frame(height: wide ? 100 : 74).overlay { Image(uiImage: image).resizable().scaledToFill() }.clipShape(.rect(cornerRadius: 9))
                        }
                    }
                    .accessibilityHidden(true)
                } else if wide { SampleFan(size: 0.56).frame(width: 190, height: 100) }
                HStack(spacing: 8) { Text("Make it"); Image(systemName: "arrow.right") }.font(.headline).foregroundStyle(Color.onWalnut)
                    .padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: wide ? nil : .infinity, minHeight: 46).solid(.rect(cornerRadius: 12))
            }
            .padding(16).plate(.surface, 18).contentShape(.rect)
        }
        .quietButton()
    }

    /// The one to try first, large and playing.
    private func hero(_ template: Template) -> some View {
        NavigationLink(value: Step.look(template, Template.allCases)) {
            VStack(alignment: .leading, spacing: 6) {
                Text("FEATURED TEMPLATE").font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(Color.brass)
                Text(template.title).font(.display(.largeTitle))
                Text(template.detail).font(.subheadline).opacity(0.85).frame(maxWidth: 300, alignment: .leading)
                HStack(spacing: 10) { Image(systemName: "sparkles"); Text("Try it"); Image(systemName: "arrow.right") }.font(.headline).padding(.horizontal, 22).padding(.vertical, 12)
                    .foregroundStyle(Color.onWalnut).solid(.rect(cornerRadius: 16)).padding(.top, 12)
            }
            .multilineTextAlignment(.leading).padding(onMac ? 32 : 20)
            .frame(maxWidth: .infinity, minHeight: onMac ? 340 : shortPhone && textSize <= .xLarge ? 236 : 300, alignment: onMac ? .leading : .bottomLeading)
            .overlay(alignment: .bottomTrailing) { if onMac { Image(systemName: "play.fill").font(.title3).frame(width: 52, height: 52).background(.black.opacity(0.25), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1) }.padding(24).accessibilityHidden(true) } }
            .film(template, wide: true, dim: textSize.isAccessibilitySize)
        }
        .quietButton()
    }

    /// The newest designs: one large, two beside it.
    private var showcase: some View {
        let stacks = textSize.isAccessibilitySize, all = Template.newest
        let outer = onMac && !stacks ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 16)), inner = stacks ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 16))
        return outer {
            poster(all[0], large: true)
            inner { ForEach(all.dropFirst()) { poster($0, large: false) } }
        }
    }

    private func poster(_ template: Template, large: Bool) -> some View {
        NavigationLink(value: Step.look(template, Template.allCases)) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New · \(template.kind)").font(.footnote.weight(.medium))
                Text(template.title).font(.display(large ? .largeTitle : .title2))
                Spacer(minLength: 110)
                // Its own words already say it, right where this line would be.
                if template != .threeWords { Text(template.detail).font(large ? .subheadline : .footnote).lineLimit(textSize.isAccessibilitySize ? nil : 3).frame(maxWidth: 300, alignment: .leading) }
                Image(systemName: "arrow.right").font(.subheadline.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 36, height: 36).overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1) }.padding(.top, 8).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading).padding(16)
            .frame(maxWidth: .infinity, minHeight: onMac ? 300 : large ? 230 : 280, alignment: .leading)
            .film(template)
        }
        .quietButton()
    }

    /// The name in two tones, with the two places to look.
    private var masthead: some View {
        HStack(spacing: 28) {
            HStack(spacing: 12) {
                Image(systemName: AppTool.templates.symbol).font(.title).foregroundStyle(Color.gold).accessibilityHidden(true)
                Text("Templates").font(.display(.largeTitle)).foregroundStyle(Color.ink)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Templates").accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            place("Gallery", nil, on: group != .saved) { if group == .saved { group = .all } }
            place("Favorites", "heart", on: group == .saved) { group = .saved }
        }
    }

    private func place(_ title: String, _ symbol: String?, on: Bool, _ go: @escaping () -> Void) -> some View {
        Button { search = ""; withAnimation(.snappy) { go() } } label: {
            HStack(spacing: 8) { if let symbol { Image(systemName: symbol).accessibilityHidden(true) }; Text(title) }
                .font(.headline.weight(on ? .semibold : .regular)).foregroundStyle(on ? Color.ink : Color.muted)
                .padding(.horizontal, 8).frame(minHeight: 44)
                .overlay(alignment: .bottom) { if on { Capsule().fill(Color.gold).frame(height: 3) } }.contentShape(.rect)
        }
        .quietButton().accessibilityAddTraits(on ? .isSelected : [])
    }

    private var pills: some View {
        ScrollViewReader { row in
            ScrollView(.horizontal) {
                HStack(spacing: onMac ? 10 : 8) {
                    // Close together on an iPhone, so all of them are in sight. A Mac has room for Favorites at the top.
                    ForEach(Group.allCases.filter { !onMac || $0 != .saved }, id: \.self) { item in
                        Button { withAnimation(.snappy) { group = item; row.scrollTo(item) } } label: {
                            (item == .saved ? Text(Image(systemName: group == .saved ? "heart.fill" : "heart")) : Text(item.rawValue))
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, onMac ? 16 : 12).frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(group == item ? Color.onWalnut : Color.ink)
                                .gloss(group == item, in: .capsule).contentShape(.capsule)
                        }
                        .quietButton().accessibilityLabel(item.rawValue).accessibilityAddTraits(group == item ? .isSelected : [])
                    }
                }
            }
            // As wide as the screen: past its own edge a row is still drawn, but can't be tapped.
            .contentMargins(.horizontal, onMac ? 0 : 20, for: .scrollContent).padding(.horizontal, onMac ? 0 : -20)
            .scrollIndicators(.hidden).scrollClipDisabled().sensoryFeedback(.selection, trigger: group)
        }
    }

    /// Swiping stays within what the page lists, `among` when more than the grid belongs to it.
    private func grid(_ templates: [Template], among: [Template]? = nil) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: onMac ? 16 : 12, alignment: .top), count: onMac ? 4 : textSize.isAccessibilitySize ? 1 : 2), spacing: onMac ? 16 : 12) {
            ForEach(templates) { template in
                NavigationLink(value: Step.look(template, among ?? templates)) {
                    VStack(alignment: .leading, spacing: 8) {
                        TemplateCover(template: template)
                        HStack(spacing: 4) {
                            Text(template.kind).font(.caption2.weight(.semibold)).foregroundStyle(Color.brass).padding(.horizontal, 8).padding(.vertical, 4).background(Color.chosen, in: .capsule)
                            Spacer(minLength: 0)
                            Text(template.count).font(.caption2).foregroundStyle(Color.muted)
                        }
                        .lineLimit(1).minimumScaleFactor(0.8).padding(.top, 4)
                        Text(template.title).font(.display(.title3)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7)
                        HStack(alignment: .bottom, spacing: 6) {
                            Text(template.detail).font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.leading).fewLines(onMac ? 2 : 3, reserve: true)
                            if onMac { Spacer(minLength: 0); Image(systemName: "arrow.right").font(.subheadline).foregroundStyle(Color.ink) }
                        }
                    }
                    .padding(10).plate(.surface, 16)
                    .contentShape(.rect).accessibilityElement(children: .combine)
                }
            }
        }
        .quietButton()
    }

    private enum Group: String, CaseIterable {
        case all = "All", saved = "Favorites", photos = "Photo sets", words = "Words", one = "One photo"
        func holds(_ template: Template) -> Bool {
            switch self {
            case .all, .saved: true
            case .photos: [.moments, .photoDump, .filmCuts, .recap, .oneDay, .peopleFirst, .beforeAfter, .birthday, .holiday, .product].contains(template)
            case .words: [.photoWords, .storyText, .threeWords, .list, .quote, .bigWords].contains(template)
            case .one: template.most == 1
            }
        }
    }
}

/// One template at a time, as large as the screen allows. Swipe any way for the next, and one button to put your own photos in.
private struct TemplateViewer: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let all: [Template]
    let fill: (Template, [PhotosPickerItem]) -> Void
    @State private var now: Template
    @State private var picks: [PhotosPickerItem] = []
    @State private var choosing = false
    @Environment(\.dismiss) private var dismiss
    /// How far the finger has moved the picture, and whether that is up and down.
    @State private var pull: CGFloat = 0
    @State private var upright = false
    @State private var dragging = false
    /// The dark band under the video. The button sits in its middle and the title stays on the picture.
    @State private var below: CGFloat = 0
    /// How wide the picture is. On a Mac it is often narrower than the window.
    @State private var across: CGFloat = 540
    @State private var room = CGSize.zero

    init(first: Template, all: [Template], fill: @escaping (Template, [PhotosPickerItem]) -> Void) {
        self.all = all
        self.fill = fill
        _now = State(initialValue: first)
    }

    private var saved = SavedTemplates()
    private var place: Int { (all.firstIndex(of: now) ?? 0) + 1 }

    /// Slides to the one before or after, along the way asked for.
    private func go(_ step: Int, upright way: Bool = false) {
        let at = place - 1 + step
        guard all.indices.contains(at) else { return }
        (upright, now) = (way, all[at])
        pull = CGFloat(step) * (way ? room.height : room.width)
        withAnimation(.snappy(duration: 0.3)) { pull = 0 }
    }

    private var keys: [KeyPress] {
        [KeyPress(key: KeyPress.left) { go(-1) }, KeyPress(key: KeyPress.right) { go(1) }, KeyPress(key: KeyPress.up) { go(-1, upright: true) }, KeyPress(key: KeyPress.down) { go(1, upright: true) },
         KeyPress(key: "\r") { choosing = true }, KeyPress(key: "s") { saved.toggle(now) }, KeyPress(key: KeyPress.escape) { dismiss() }]
    }

    /// Someone with a mouse can't swipe, so a Mac shows where to click.
    private func turn(_ step: Int, _ symbol: String, _ label: String) -> some View {
        let ends = !all.indices.contains(place - 1 + step)
        return Button { go(step) } label: {
            Image(systemName: symbol).font(.title3.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(.white).frame(width: 52, height: 52)
                .glassEffect(.regular.interactive(), in: .circle).litEdge(.circle).contentShape(.circle)
        }
        .quietButton().keyTag(step < 0 ? "←" : "→", .foot).disabled(ends).opacity(ends ? 0.3 : 1).accessibilityLabel(label).help(label)
    }

    private func follow(_ move: CGSize) {
        if !dragging { (dragging, upright) = (true, abs(move.height) > abs(move.width)) }
        let along = upright ? move.height : move.width
        // Past the first or last there is only a little give.
        pull = (place == 1 && along > 0) || (place == all.count && along < 0) ? along / 4 : along
    }

    private func settle(_ move: CGSize, thrown: CGSize, enough: CGFloat? = nil) {
        let along = upright ? move.height : move.width, thrown = upright ? thrown.height : thrown.width
        let length = upright ? room.height : room.width, at = place - 1 + (thrown < 0 ? 1 : -1)
        if abs(thrown) > enough ?? length * 0.35, along * thrown > 0, all.indices.contains(at) {
            // The next one takes over where it is, then slides the rest of the way.
            now = all[at]
            pull += thrown < 0 ? length : -length
        }
        dragging = false
        withAnimation(.snappy(duration: 0.3)) { pull = 0 }
    }

    var body: some View {
        GeometryReader { safe in
            let edges = safe.safeAreaInsets
            let size = CGSize(width: safe.size.width + edges.leading + edges.trailing, height: safe.size.height + edges.top + edges.bottom)
            // The video spans the screen from its very top. Phones are taller than it, so nothing is cropped and the button sits below.
            let tall = min(size.height, size.width * 16 / 9)
            ZStack(alignment: .top) {
                // The one shown, and its neighbors waiting on the side the finger moves along.
                ForEach(all.enumerated().filter { abs($0.offset - (place - 1)) < 2 }, id: \.element) { index, template in
                    let steps = CGFloat(index - (place - 1))
                    ZStack(alignment: .top) {
                        Color.black
                        TemplatePreview(template: template, plays: template == now, corner: 0).frame(width: tall * 9 / 16, height: tall)
                    }
                        .frame(width: size.width, height: size.height).clipped()
                        .offset(x: upright ? 0 : steps * size.width + pull, y: upright ? steps * size.height + pull : 0)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipped().contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 12)
                .onChanged { follow($0.translation) }
                .onEnded { settle($0.translation, thrown: $0.predictedEndTranslation) })
            .ignoresSafeArea()
            .onChange(of: size, initial: true) { room = size }
        }
        // The arrow keys do on a Mac what a swipe does on an iPhone.
        .background { if onMac { PageKeys(isOn: !choosing, keys: keys).accessibilityHidden(true) } }
        .photosPicker(isPresented: $choosing, selection: $picks, maxSelectionCount: now.most + 3, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .onGeometryChange(for: CGFloat.self) { max(0, $0.size.height + $0.safeAreaInsets.top - ($0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing) * 16 / 9) } action: { below = $0 }
        .onGeometryChange(for: CGFloat.self) { min($0.size.width, ($0.size.height + $0.safeAreaInsets.top) * 9 / 16) } action: { across = $0 }
        .background(Color.black.ignoresSafeArea())
        // Keeps the clock and the Back button readable over a bright picture. On a Mac they are beside it.
        .overlay(alignment: .top) { if !onMac { LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.5), location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom).frame(height: 110).ignoresSafeArea(edges: .top).allowsHitTesting(false) } }
        .overlay(alignment: .bottom) { controls.environment(\.colorScheme, .dark) }
        .overlay {
            if onMac {
                HStack { turn(-1, "chevron.left", "Previous template"); Spacer(); turn(1, "chevron.right", "Next template") }
                    .frame(maxWidth: 760).padding(.horizontal, 24).environment(\.colorScheme, .dark)
            }
        }
        // Two fingers on a trackpad.
        .gesture(ScrollSwipe(moved: follow) { settle($0, thrown: $1, enough: 120) })
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: now)
        .onChange(of: picks) { _, chosen in
            guard !chosen.isEmpty else { return }
            fill(now, chosen)
            picks = []
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: max(14, below / 2 - 27 + 12)) {
            HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(now.title).font(.display(.title))
                // Which one it is stays down here: in the top corner it covered the titles in some pictures.
                // Very large text keeps to one line, or the name lands on the picture's own words.
                let roomy = textSize.isAccessibilitySize, about = "\(now.count), \(now.seconds) seconds", spot = all.count > 1 ? " · \(place)\u{00A0}of\u{00A0}\(all.count)" : ""
                Text(roomy ? about : about + spot).font(.subheadline).monospacedDigit().opacity(0.9).lineLimit(roomy ? 1 : nil).minimumScaleFactor(roomy ? 0.7 : 1).accessibilityLabel(about + spot)
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 4)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Swipe up or down for another template")
            .accessibilityAdjustableAction { way in
                let at = place - 1 + (way == .increment ? 1 : -1)
                if all.indices.contains(at) { now = all[at] }
            }
                Spacer(minLength: 0)
                Button { saved.toggle(now) } label: {
                    Image(systemName: saved.has(now) ? "heart.fill" : "heart").font(.title3.weight(.semibold)).contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white).frame(width: 52, height: 52).glassEffect(.regular.interactive(), in: .circle).litEdge(.circle).contentShape(.circle)
                }
                .quietButton().keyTag("S", .foot).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityLabel(saved.has(now) ? "Remove from favorites" : "Add to favorites")
                .sensoryFeedback(.selection, trigger: saved.has(now))
            }
            PhotosPicker(selection: $picks, maxSelectionCount: now.most + 3, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                Label(now.most == 1 ? "Add your photo" : "Add your photos", systemImage: "photo.badge.plus").font(.headline).foregroundStyle(Color.onWalnut)
                    .frame(maxWidth: .infinity, minHeight: 54).gloss(true, in: .capsule).contentShape(.capsule)
            }
            .quietButton().keyTag("Return", .corner)
        }
        .readable(min(500, max(300, across - 40)))
        .padding(.horizontal, 20).padding(.bottom, max(8, below / 2 - 27))
        // Fades in above the words, and is dark enough where they start for the lightest picture.
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black.opacity(0.42)], startPoint: .top, endPoint: .bottom).frame(height: 50)
                LinearGradient(colors: [.black.opacity(0.42), .black.opacity(0.75)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.3))
            }
            .padding(.top, -50).ignoresSafeArea().allowsHitTesting(false)
        }
        // Any larger, and it covers the picture's own words.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

private extension PhotoFix {
    var symbol: String {
        switch self { case .restore: "wand.and.stars"; case .colorize: "paintpalette"; case .blackAndWhite: "circle.lefthalf.filled"; case .oldPhoto: "photo.artframe" }
    }
}

/// Templates kept for later, by name.
struct SavedTemplates {
    @AppStorage("savedTemplates") private var names = ""
    private var list: [String] { names.split(separator: ",").map(String.init) }
    func has(_ template: Template) -> Bool { list.contains(template.rawValue) }
    func toggle(_ template: Template) { names = (has(template) ? list.filter { $0 != template.rawValue } : list + [template.rawValue]).joined(separator: ",") }
}

extension Template {
    /// The one someone means by these words: by its name first, then by what it does.
    static func meant(by search: String) -> Template? {
        allCases.first { $0.title.localizedStandardContains(search) } ?? allCases.first { $0.matches(search) }
    }
    func matches(_ search: String) -> Bool {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace)
        let text = "\(title) \(detail) \(self == .holiday ? "christmas new year winter" : self == .recap ? "2026 year memories" : self == .birthday ? "party" : self == .peopleFirst ? "family friends faces" : self == .oneDay ? "today diary trip" : self == .beforeAfter ? "makeover change progress transformation" : self == .list ? "top five favorites tips countdown" : self == .product ? "shop sell ad" : isDeep ? "depth parallax people pets" : "")".lowercased()
        return words.allSatisfy { text.contains($0) }
    }
}

private extension Template {
    var kind: String { most == 1 ? "One photo" : [.photoWords, .storyText, .threeWords, .list, .bigWords].contains(self) ? "Words" : "Photo set" }
    /// The newest ones, shown larger.
    static let newest: [Template] = [.moments, .photo3D, .peopleFirst]
    var count: String { self == .bigWords ? "One per word" : most == 1 ? "1 photo" : "\(most) photos" }
    /// The most pictures to offer. Big words can grow with its sentence.
    var most: Int { self == .bigWords ? 10 : room(lines.map(\.text)) }
    var seconds: Int { Int(slots(lines.map(\.text)).reduce(0) { $0 + $1.length }.rounded()) }
}

private extension View {
    /// Puts a template's sample behind white words, dark where they stand.
    /// The wide one has a sample of its own, and on a Mac it stays whole beside the words.
    /// `dim` is for very large text, which reaches the bright part of the picture.
    func film(_ template: Template, wide: Bool = false, dim: Bool = false) -> some View {
        let beside = wide && onMac, shape = wide ? 16.0 / 9 : 9.0 / 16
        return foregroundStyle(.white).environment(\.colorScheme, .dark)
            .background {
                GeometryReader { card in
                    let size = card.size, width: CGFloat = beside ? min(size.width, size.height * shape) : max(size.width, size.height * shape * (template == .oneDay ? 1.42 : 1)), edge = 1 - width / max(1, size.width)
                    let height = width / shape
                    TemplatePreview(template: template, corner: 0, wide: wide).frame(width: width, height: height)
                        // One day has a title and times of its own above its prints, so they go past the top edge. Three words sit between the name and the line about it. 3D photo shows who stands in front.
                        .position(x: beside ? size.width - width / 2 : size.width / 2, y: template == .oneDay ? size.height - height / 2 : template == .threeWords ? height / 2 : template == .photo3D ? max(size.height - height / 2, height * 0.1) : size.height / 2)
                    if beside {
                        LinearGradient(stops: [.init(color: .umber, location: edge), .init(color: .umber.opacity(0), location: min(1, edge + 0.34))], startPoint: .leading, endPoint: .trailing)
                    } else if !wide {
                        LinearGradient(stops: [.init(color: .umber.opacity(0.88), location: 0), .init(color: .umber.opacity(0.55), location: 0.32), .init(color: .umber.opacity(0.12), location: 0.5), .init(color: .umber.opacity(0.6), location: 0.68), .init(color: .umber.opacity(0.92), location: 1)], startPoint: .top, endPoint: .bottom)
                    } else {
                        LinearGradient(stops: [.init(color: .black.opacity(0.9), location: 0), .init(color: .black.opacity(0.72), location: 0.5), .init(color: .black.opacity(0.2), location: 0.85), .init(color: .black.opacity(0.1), location: 1)], startPoint: .bottom, endPoint: .top)
                        if dim { Color.black.opacity(0.55) }
                    }
                }
                .background(Color.umber)
            }
            .clipShape(.rect(cornerRadius: 18)).litEdge(.rect(cornerRadius: 18)).contentShape(.rect(cornerRadius: 18)).accessibilityElement(children: .combine)
    }
}

private extension Color { static let umber = Color(red: 0.20, green: 0.155, blue: 0.11) }

/// A template's sample on its card, short enough to see many at once. Designs made of words stay whole.
private struct TemplateCover: View {
    let template: Template
    var body: some View {
        let whole = template.kind == "Words", top = !whole && (template.startsAtTop || template == .photoDump)
        Color.black.aspectRatio(onMac ? 1.12 : 0.86, contentMode: .fit)
            .overlay { if whole, let picture = TemplatePreview.picture(template) { Image(uiImage: picture).resizable().scaledToFill().blur(radius: 16).opacity(0.75) } }
            .overlay(alignment: top ? .top : .center) {
                TemplatePreview(template: template, corner: 0).aspectRatio(9 / 16, contentMode: whole ? .fit : .fill)
                    // Nothing stands in the first part, which TikTok covers.
                    .alignmentGuide(.top) { $0.height * 0.09 }
            }
            .clipShape(.rect(cornerRadius: 10))
    }
}

/// The sample, playing in a loop. With Reduce Motion it is a still.
struct TemplatePreview: View {
    let template: Template
    var plays = true
    var corner: CGFloat = 18
    var wide = false
    @Environment(\.accessibilityReduceMotion) private var still
    private var name: String { "template-\(template.rawValue)\(wide ? "-wide" : "")" }
    var body: some View {
        Color.black.aspectRatio(wide ? 16 / 9 : 9 / 16, contentMode: .fit)
            .overlay { if let image = UIImage(named: "\(name).jpg") { Image(uiImage: image).resizable().scaledToFill() } }
            .overlay { if !still, let url = Bundle.main.url(forResource: name, withExtension: "mp4") { Loop(url: url, plays: plays) } }
            .clipShape(.rect(cornerRadius: corner)).accessibilityHidden(true)
    }
    static func picture(_ template: Template) -> UIImage? { UIImage(named: "template-\(template.rawValue).jpg") }

    private struct Loop: UIViewRepresentable {
        let url: URL
        let plays: Bool
        final class Screen: UIView {
            override class var layerClass: AnyClass { AVPlayerLayer.self }
            let player = AVQueuePlayer().plain()
            var looper: AVPlayerLooper?
            var plays = true { didSet { if plays != oldValue { if plays { player.seek(to: .zero) }; update() } } }
            func update() { if window != nil, plays { player.play() } else { player.pause() } }
            override func didMoveToWindow() { update() }
        }
        func makeUIView(context: Context) -> Screen {
            let screen = Screen()
            screen.plays = plays
            screen.player.isMuted = true
            screen.player.preventsDisplaySleepDuringVideoPlayback = false
            screen.looper = AVPlayerLooper(player: screen.player, templateItem: AVPlayerItem(url: url))
            (screen.layer as? AVPlayerLayer)?.player = screen.player
            (screen.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
            return screen
        }
        func updateUIView(_ screen: Screen, context: Context) { screen.plays = plays }
        static func dismantleUIView(_ screen: Screen, coordinator: ()) { screen.player.pause(); screen.looper?.disableLooping() }
    }
}

private struct TemplatePage: View {
    let template: Template
    let make: (TemplateOrder) -> Void
    @State private var texts: [String]
    /// Chosen before this page opened, and loaded once.
    @State private var first: [PhotosPickerItem]
    @State private var picks: [PhotosPickerItem] = []
    @State private var items: [TemplateItem] = []
    @State private var loading: Task<Void, Never>?
    /// How many of the picked ones couldn't be opened, and why.
    @State private var missing = 0
    @State private var trouble: (any Error)?
    @State private var choosing = false
    @State private var sound = false
    @State private var previewing = false
    @State private var grain = false
    @State private var light = false
    @State private var tune: Tune?
    @State private var player = TunePlayer()
    @State private var finished: UIImage?
    @State private var previousOrder: [UUID]?
    @State private var handedOver = false
    /// The photo being worked on, if any.
    @State private var fixing: UUID?
    @State private var fixFailed = false
    /// The words under each photo of One day, as last written by the app.
    @State private var stamped: [String]
    /// The line being typed, if any.
    @FocusState private var line: Int?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var still

    init(template: Template, first: [PhotosPickerItem], make: @escaping (TemplateOrder) -> Void) {
        self.template = template
        self.make = make
        _first = State(initialValue: first)
        _texts = State(initialValue: template.lines.map(\.text))
        _stamped = State(initialValue: template.lines.dropFirst().map(\.text))
    }

    private var spots: Int { template.room(texts) }
    private var most: Int { (template == .bigWords ? 10 : spots) + 3 }
    private var order: TemplateOrder { TemplateOrder(template: template, texts: texts, items: items, sound: sound, grain: grain, light: light, tune: tune) }

    var body: some View { ScrollViewReader { page($0) } }

    /// The photos may have been picked from further down, with the button at the foot of the page.
    private func showTrouble(_ list: ScrollViewProxy) {
        guard missing > 0 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(150)) // until its row is there
            withAnimation(still ? nil : .snappy) { list.scrollTo("trouble", anchor: textSize.isAccessibilitySize ? .top : .center) }
        }
    }

    private func page(_ list: ScrollViewProxy) -> some View {
        Form { Group {
            Section {
                if !items.isEmpty {
                    strip
                    if items.count > 1 {
                        Button(previousOrder == nil ? "Pick for me" : "Restore order",
                               systemImage: previousOrder == nil ? "wand.and.stars" : "arrow.uturn.backward") {
                            arrange()
                        }.dims(icon: true).disabled(loading != nil || fixing != nil)
                    }
                    Button("Preview with my media", systemImage: "play.rectangle") { player.stop(); previewing = true }
                        .dims(icon: true).disabled(loading != nil || fixing != nil)
                }
                PhotosPicker(selection: $picks, maxSelectionCount: most, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                    HStack {
                        Label(items.isEmpty ? "Choose photos and videos" : "Choose again", systemImage: "photo.on.rectangle.angled")
                        if loading != nil { Spacer(); ProgressView() }
                    }
                    .frame(minHeight: 32)
                }
                .dims(icon: true).disabled(loading != nil || fixing != nil)
                if missing > 0, loading == nil { PickNotice(count: missing, error: trouble).id("trouble") }
            } header: { Text("Photos and videos").foregroundStyle(Color.muted) } footer: { Text(count).foregroundStyle(Color.muted) }
            Section {
                ForEach(template.lines.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.lines[index].prompt).font(.caption).foregroundStyle(Color.muted)
                        LineField(name: template.lines[index].prompt, text: $texts[index]).focused($line, equals: index)
                    }
                    .accessibilityElement(children: .contain)
                }
            } header: { Text("Words").foregroundStyle(Color.muted) } footer: { Text(template == .bigWords ? "Each word gets a picture of its own." : "Leave a line empty to skip it.").foregroundStyle(Color.muted) }
            Section {
                VStack(spacing: 16) {
                    Color.stage.aspectRatio(16 / 11, contentMode: .fit)
                        .overlay { if let picture = finished { Image(uiImage: picture).resizable().scaledToFill() } }
                        .clipShape(.rect(cornerRadius: 10)).frame(maxWidth: 460).accessibilityHidden(true)
                    // Side by side while both words fit, else one above the other.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { switchPill("Grain", $grain); switchPill("Light", $light) }
                        VStack(spacing: 12) { switchPill("Grain", $grain); switchPill("Light", $light) }
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            } header: { Text("Finish").foregroundStyle(Color.muted) } footer: { Text("Grain adds the texture of film. Light adds a warm glow at the edge. You can change both later under Speed, zoom, color.").foregroundStyle(Color.muted) }
            if items.contains(where: { !$0.isPhoto }) {
                Section { Toggle("Keep the sound of your videos", isOn: $sound) }
            }
            Section {
                music.onChange(of: tune) { _, now in if let now { player.play(now) } else { player.stop() } }
            } footer: { Text((template == .moments ? "Pick a tune and your photos land on its beat. The tunes were made for LineCut, so you can post videos with them." : "Made for LineCut, so you can post videos with it.") + " You can add your own music in the editor.").foregroundStyle(Color.muted) }
        }.listRowBackground(Color.surface) }
        .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).readableForm(760).backdrop()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(template.title).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $previewing) {
            TrendFramePreview(order: order)
        }
        .safeAreaInset(edge: .bottom) {
            // Very large, it would cover the words being typed.
            if line == nil || !textSize.isAccessibilitySize {
                // Without photos there is nothing to make yet, so it asks for them.
                let empty = items.isEmpty && loading == nil
                Button {
                    if empty { choosing = true; return }
                    handedOver = true
                    player.stop()
                    make(order)
                } label: {
                    Text(empty ? (spots == 1 ? "Add your photo" : "Add your photos") : loading != nil ? "Getting your photos ready…" : "Make video").frame(maxWidth: .infinity, minHeight: 34)
                }
                .mainButton().disabled(loading != nil || fixing != nil)
                .padding(.horizontal, 20).padding(.vertical, 10).readable(760).fadesPage()
            }
        }
        .photosPicker(isPresented: $choosing, selection: $picks, maxSelectionCount: most, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        // By file, not by photo: a restored or recolored photo is the same photo with a new file.
        .task(id: [items.first?.url.path ?? "", "\(grain)", "\(light)"]) { await showFinish() }
        .onChange(of: picks) { _, now in if !now.isEmpty { load(now) } }
        .onChange(of: items.map(\.id)) { if loading == nil { stamp() } }
        .onChange(of: loading == nil) { _, done in if done { stamp(); showTrouble(list) } }
        .onAppear { if !first.isEmpty { load(first); first = [] } }
        .popup { $0.alert("Couldn't change this photo", isPresented: $fixFailed) { Button("OK", role: .cancel) {}.keyboardShortcut(.defaultAction) } message: { Text("The photo is as it was. Try again, or use another photo.") } }
        .onDisappear {
            player.stop()
            if !handedOver { loading?.cancel(); clear() }
            Task { await PhotoFix.finish() }
        }
    }

    /// The whole row opens the tunes. On a Mac a picker would open them only from the tune's name.
    @ViewBuilder private var music: some View {
        if onMac {
            Menu {
                Group {
                    Toggle("None", isOn: isChosen(nil))
                    ForEach(Tune.everyday) { Toggle($0.name, systemImage: $0.symbol, isOn: isChosen($0)) }
                    Section { ForEach(Tune.southIndian) { Toggle($0.name, systemImage: $0.symbol, isOn: isChosen($0)) } } header: { Text("South Indian").foregroundStyle(Color.muted) }
                }
                .menuChoices()
            } label: {
                HStack {
                    Label { Text("Music").foregroundStyle(Color.ink) } icon: { Image(systemName: "music.note") }
                    Spacer()
                    if let tune { Label(tune.name, systemImage: tune.symbol) } else { Text("None") }
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.brass).padding(.horizontal, 20).frame(minHeight: 46).contentShape(.rect)
            }
            .flatMenu().listRowInsets(EdgeInsets()).accessibilityLabel("Music, \(tune?.name ?? "None")")
        } else {
            // No size or style of its own: either one leaves only the tune's name to tap, not the whole row.
            Picker(selection: $tune) {
                Text("None").tag(Tune?.none)
                ForEach(Tune.everyday) { Label($0.name, systemImage: $0.symbol).tag(Tune?.some($0)) }
                Section("South Indian") { ForEach(Tune.southIndian) { Label($0.name, systemImage: $0.symbol).tag(Tune?.some($0)) } }
            } label: { Label("Music", systemImage: "music.note") } currentValueLabel: { Text(tune?.name ?? "None") }
        }
    }

    private func isChosen(_ one: Tune?) -> Binding<Bool> { Binding { tune == one } set: { _ in tune = one } }

    private func switchPill(_ title: String, _ on: Binding<Bool>) -> some View {
        Button { withAnimation(.snappy) { on.wrappedValue.toggle() } } label: {
            HStack(spacing: 10) {
                Circle().fill(on.wrappedValue ? Color.onWalnut : Color.gold).frame(width: 22, height: 22)
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1).fixedSize().foregroundStyle(on.wrappedValue ? Color.onWalnut : Color.ink)
            }
            .environment(\.layoutDirection, on.wrappedValue ? .rightToLeft : .leftToRight)
            .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 44)
            .background(on.wrappedValue ? Color.walnut : Color.chosen, in: .capsule)
            .overlay { Capsule().strokeBorder(Color.gold.opacity(0.5), lineWidth: 1) }.ownFace().contentShape(.capsule)
        }
        .quietButton().sensoryFeedback(.selection, trigger: on.wrappedValue)
        .accessibilityLabel(title).accessibilityValue(on.wrappedValue ? "On" : "Off").accessibilityAddTraits(.isToggle)
    }

    /// What the finish does to the first photo, or to the sample until there is one.
    private func showFinish() async {
        guard let picture = items.first?.picture ?? TemplatePreview.picture(template), let plain = picture.cgImage else { return }
        let grain = grain, light = light
        let made = await Task.detached { FilmFinish.still(plain, grain: grain, light: light) }.value
        if !Task.isCancelled { finished = made.map { UIImage(cgImage: $0, scale: 1, orientation: picture.imageOrientation) } ?? picture }
    }

    private func arrange() {
        if let previousOrder {
            let current = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            items = previousOrder.compactMap { current[$0] }
            self.previousOrder = nil
            return
        }
        let candidates: [(duration: Double?, aspect: Double)] = items.map { item in
            let size = item.picture.size
            return (item.isPhoto ? nil : item.length, Double(size.width / max(1, size.height)))
        }
        previousOrder = items.map(\.id)
        let order = template.arrangement(texts, candidates: candidates, beat: tune?.beat)
        let original = items
        items = order.map { original[$0] }
    }

    private var count: String {
        var text = spots == 1 ? "Uses one." : "Uses up to \(spots)."
        if !items.isEmpty, items.count < spots { text = "\(items.count) of \(spots) chosen. They repeat to fill the rest." }
        if items.count > spots { text = spots == 1 ? "Only the first one is used." : "Only the first \(spots) fit." }
        if template == .oneDay { text += " They go in the order they were taken." }
        if template == .beforeAfter { text += " The older one goes first." }
        if template == .peopleFirst { text += " Photos with faces go first." }
        if template.isDeep { text += spots == 1 ? " A photo with a person or a pet in front looks best." : " Photos with a person or a pet in front look best." }
        if items.contains(where: \.isPhoto) { text += " \(onMac ? "Click" : "Tap") a photo to restore it, change its look or move it." } else if items.count > 1 { text += " \(onMac ? "Click" : "Tap") a video to move or remove it." }
        if items.count > 1, template != .beforeAfter { text += " Pick for me matches framing and clip length." }
        return text
    }

    /// On a Mac they wrap, because a mouse can't scroll them sideways.
    @ViewBuilder private var strip: some View {
        if onMac { FlowLayout(gap: 10) { pictures.padding(.vertical, 5) }.padding(.vertical, 5) }
        else { ScrollView(.horizontal) { HStack(spacing: 10) { pictures } }.scrollIndicators(.hidden) }
    }

    private var pictures: some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            Menu {
                if item.isPhoto {
                    Section {
                        ForEach(PhotoFix.allCases.filter { $0 != .colorize || item.canColorize }, id: \.self) { fix in
                            Toggle(fix.title, systemImage: fix.symbol, isOn: Binding { item.fixes.contains(fix) } set: { change(item, fix, $0) })
                        }
                    } header: { Text("Photo").foregroundStyle(Color.muted) }
                    .menuChoices()
                }
                if index > 0 { Button("Move earlier", systemImage: "arrow.left") { withAnimation { items.swapAt(index, index - 1) } } }
                if index + 1 < items.count { Button("Move later", systemImage: "arrow.right") { withAnimation { items.swapAt(index, index + 1) } } }
                Button("Remove", systemImage: "trash", role: .destructive) { item.remove(); withAnimation { items.removeAll { $0.id == item.id } } }.tint(.red)
            } label: {
                Image(uiImage: item.picture).resizable().scaledToFill().frame(width: 66, height: 88).clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .bottomTrailing) { if !item.isPhoto { Image(systemName: "video.fill").font(.caption2).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(.white).padding(5).background(.black.opacity(0.55), in: .circle).padding(4) } }
                    .overlay(alignment: .bottomTrailing) { if !item.fixes.isEmpty { Image(systemName: "wand.and.stars").font(.caption2).foregroundStyle(.white).padding(5).background(Color.accentColor, in: .circle).padding(4).dynamicTypeSize(...DynamicTypeSize.xLarge) } }
                    .overlay { if fixing == item.id { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.5), in: .rect(cornerRadius: 10)) } }
                    .opacity(index < spots ? 1 : 0.35).litEdge(.rect(cornerRadius: 10))
            }
            .flatMenu(nil)
            .disabled(fixing != nil || loading != nil)
            .accessibilityValue(fixing == item.id ? "Working" : item.fixes.map(\.title).sorted().joined(separator: ", "))
            .accessibilityLabel("\(item.isPhoto ? "Photo" : "Video") \(index + 1) of \(items.count)")
        }
    }

    private func change(_ item: TemplateItem, _ fix: PhotoFix, _ on: Bool) {
        var fixes = item.fixes
        if on {
            // Color and a black and white look undo each other.
            if fix == .colorize { fixes.subtract([.blackAndWhite, .oldPhoto]) } else if fix != .restore { fixes.subtract([.colorize, .blackAndWhite, .oldPhoto]) }
            fixes.insert(fix)
        } else { fixes.remove(fix) }
        fixing = item.id
        Task {
            defer { fixing = nil }
            do {
                let made = try await item.fixed(fixes)
                // The page may have closed or the photo gone in the meantime.
                guard let at = items.firstIndex(where: { $0.id == item.id }) else { if made.original != nil { try? FileManager.default.removeItem(at: made.url) }; return }
                items[at] = made
                if item.original != nil { try? FileManager.default.removeItem(at: item.url) }
            } catch { fixFailed = true }
        }
    }

    private func load(_ picks: [PhotosPickerItem]) {
        clear()
        (missing, trouble) = (0, nil)
        loading = Task {
            for pick in picks {
                guard !Task.isCancelled else { break }
                do {
                    let item = try await TemplateItem.load(pick)
                    // The page can close while a large video is still being copied.
                    if Task.isCancelled { item.remove(); break }
                    items.append(item)
                } catch {
                    if Task.isCancelled { break }
                    missing += 1
                    if trouble == nil { trouble = error }
                }
            }
            if missing > 0, !Task.isCancelled { Spoken.say(PickNotice.title(missing)) }
            sort()
            loading = nil
            self.picks = []
        }
    }

    /// Some designs have an order of their own. It can still be changed by hand.
    private func sort() {
        if template == .oneDay || template == .beforeAfter, items.allSatisfy({ $0.taken != nil }) { items.sort { $0.taken! < $1.taken! } }
        if template == .peopleFirst { items = items.filter(\.hasPeople) + items.filter { !$0.hasPeople } }
    }

    /// Writes the times under the photos, but never over words someone typed.
    private func stamp() {
        guard template == .oneDay, items.contains(where: { $0.taken != nil }) else { return }
        let now = TemplateItem.times(items, places: spots)
        for (at, time) in now.enumerated() where texts[at + 1] == stamped[at] { (texts[at + 1], stamped[at]) = (time, time) }
    }

    private func clear() {
        previousOrder = nil
        for item in items { item.remove() }
        items = []
    }
}

/// The same composition as Make video, without creating a library project.
private struct TrendFramePreview: View {
    let order: TemplateOrder
    @Environment(\.dismiss) private var dismiss
    @State private var player = AVPlayer().plain()
    @State private var folder: URL?
    @State private var failure = false

    var body: some View {
        NavigationStack {
            Group {
                if failure {
                    ContentUnavailableView("Couldn't preview", systemImage: "film",
                        description: Text("Check your media and available space. Your choices are still here."))
                } else if folder != nil {
                    VideoPlayer(player: player)
                } else { ProgressView("Preparing preview…") }
            }
            .navigationTitle(order.template.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
                let project = try await Library.assemble(order, in: home, preview: true)
                let movie = try await previewMovie(project, folder: home)
                try Task.checkCancellation()
                player.replaceCurrentItem(with: movie.item())
                folder = home
                player.play()
            } catch {
                try? FileManager.default.removeItem(at: home)
                if !Task.isCancelled { failure = true }
            }
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
            if let folder { try? FileManager.default.removeItem(at: folder) }
            folder = nil
        }
    }
}
