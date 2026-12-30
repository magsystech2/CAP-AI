import AVFoundation
import PhotosUI
import SwiftUI
import KeelCore

enum Workspace: String, CaseIterable {
    case home = "Home", projects = "Projects", camera = "Film", batch = "Multi", profile = "You", surprise = "Surprise", tools = "All tools"
    /// An iPhone opens Surprise and All tools from Home, as its bar is full.
    static let bar = allCases.filter { $0 != .surprise && $0 != .tools }
    var icon: String {
        switch self {
        case .home: "house"
        case .camera: "video.fill"
        case .projects: "play.rectangle"
        case .batch: "square.3.layers.3d"
        case .profile: "person"
        case .surprise: "gift"
        case .tools: "square.grid.2x2"
        }
    }
}

struct WorkspaceBar: View {
    @Binding var selection: Workspace
    let busy: Bool
    let record: () -> Void
    /// All tools belongs to Home, so Home stays lit and leads back.
    private var lit: Workspace { selection == .tools ? .home : selection }
    @Namespace private var marks
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Workspace.bar, id: \.self) { item in
                Button {
                    if item == .camera { record() } else { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { selection = item } }
                } label: {
                    if item == .camera {
                        Image(systemName: item.icon).font(.title3).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(Color.onWalnut)
                            .frame(width: 54, height: 54).background(Color.walnut, in: .circle)
                            .frame(maxWidth: .infinity).contentShape(.rect)
                    } else {
                        VStack(spacing: 3) {
                            Image(systemName: item.icon).symbolVariant(lit == item ? .fill : .none).font(.body.weight(.semibold)).frame(height: 24)
                            Text(item.rawValue).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background { if lit == item { Capsule().fill(Color.chosen) } }
                        .contentShape(.rect)
                    }
                }
                .disabled(busy && item == .camera)
                .foregroundStyle(lit == item ? Color.brass : Color.ink)
                .quietButton()
                .accessibilityLabel(item == .camera ? "Film a take" : item.rawValue)
                .accessibilityAddTraits(lit == item ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Label(item.rawValue, systemImage: item.icon) }
            }
        }.padding(5)
            .background { Capsule().fill(Color.surface).shadow(color: .black.opacity(0.14), radius: 12, y: 4) }
            .overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 0.75).allowsHitTesting(false) }
            .frame(maxWidth: onMac ? 560 : .infinity)
            .padding(.horizontal, 20).padding(.bottom, onMac ? 14 : 4)
            // Labels stop growing here so all five fit. Holding a button shows it large.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

struct ImportClip: Identifiable {
    let id = UUID()
    let name: String
    let item: PhotosPickerItem
}

struct ArrangeView: View {
    @Binding var clips: [ImportClip]
    let start: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var together = false
    @State private var chose = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var pictures: [UUID: Picture] = [:]

    struct Picture { let image: UIImage; let length: Double; var why: String? }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Result", selection: Binding { together } set: { (together, chose) = ($0, true) }) {
                        Text("Separate").tag(false)
                        Text("Combine").tag(true)
                    }.pickerStyle(.segmented)
                    Text(together ? "Make one editable project in this order, up to 60 minutes total." : "Make one editable project per clip, up to 60 minutes each.")
                        .font(.subheadline).foregroundStyle(Color.muted)
                }
                .listRowBackground(Color.surface)
                Section {
                    ForEach(clips) { clip in
                        HStack(spacing: 14) {
                            Color.hairline.frame(width: 54, height: 72)
                                .overlay {
                                    if let picture = pictures[clip.id] { Image(uiImage: picture.image).resizable().scaledToFill() }
                                    else { ProgressView() }
                                }
                                .clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.name).font(.headline)
                                if let picture = pictures[clip.id], picture.length > 0 { Text(clock(picture.length)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                                if let why = pictures[clip.id]?.why { Text(why).font(.subheadline).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .onMove { clips.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { clips.remove(atOffsets: $0) }
                    PhotosPicker(selection: $picks, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                        Label("Add photos or videos", systemImage: "plus").font(.headline).foregroundStyle(Color.brass)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                    }
                    .quietButton()
                } header: { Text("Drag to reorder").foregroundStyle(Color.muted) }
                .listRowBackground(Color.surface)
            }
            .environment(\.editMode, .constant(.active))
            .closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle("Arrange clips").navigationBarTitleDisplayMode(.inline)
            .task(id: clips.count) {
                for clip in clips where pictures[clip.id] == nil && !Task.isCancelled {
                    let picture = await Self.picture(clip.item)
                    if !Task.isCancelled { pictures[clip.id] = picture }
                }
            }
            .onChange(of: picks) { _, new in add(new) }
            // The next step floats at the thumb, where it can't be missed.
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button { dismiss() } label: { Text("Cancel").padding(.horizontal, 6) }.plainButton().fixedSize().keyboardShortcut(.cancelAction)
                    Button { start(together) } label: {
                        Label(together ? "Import as one" : clips.count == 1 ? "Import 1 clip" : "Import \(clips.count) clips", systemImage: "square.and.arrow.down").labelStyle(RoomyLabel()).frame(maxWidth: .infinity)
                    }
                    .mainButton().keyboardShortcut(.defaultAction).disabled(clips.isEmpty)
                }
                .lineLimit(1).minimumScaleFactor(0.7).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .floatingBar()
            }
        }
    }

    private func add(_ new: [PhotosPickerItem]) {
        guard !new.isEmpty else { return }
        for item in new {
            let kind = item.isPhoto ? "Photo" : "Clip"
            let last = clips.compactMap { $0.name.hasPrefix(kind) ? Int($0.name.dropFirst(kind.count + 1)) : nil }.max() ?? 0
            withAnimation { clips.append(ImportClip(name: "\(kind) \(last + 1)", item: item)) }
        }
        // A photo alone makes a poor project, so they go together unless someone chose otherwise.
        if !chose, new.contains(where: \.isPhoto) { together = true }
        picks = []
    }
}

extension ArrangeView {
    /// One small frame and the length. The copy Photos hands over is removed straight away.
    static func picture(_ item: PhotosPickerItem) async -> Picture {
        var blank = Picture(image: UIImage(systemName: "film") ?? UIImage(), length: 0)
        if item.isPhoto {
            let photo: PickedPhoto
            do { photo = try await item.handed(PickedPhoto.self) } catch { blank.why = PickTrouble.why(1, error); return blank }
            defer { try? FileManager.default.removeItem(at: photo.url) }
            return Picture(image: await UIImage(contentsOfFile: photo.url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 240, height: 240)) ?? blank.image, length: Still.length)
        }
        let url: URL
        do { url = try await PickedVideo.load(item)() } catch { blank.why = PickTrouble.why(1, error); return blank }
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 240, height: 240)
        let length = (try? await asset.load(.duration).seconds) ?? 0
        guard let frame = try? await maker.image(at: CMTime(seconds: min(0.5, length / 2), preferredTimescale: 600)).image else { return Picture(image: blank.image, length: length) }
        return Picture(image: UIImage(cgImage: frame), length: length)
    }
}

struct IntroView: View {
    let finish: () -> Void
    @State private var edited = false
    @State private var keepPause = false
    @Environment(\.dynamicTypeSize) private var textSize
    /// In sight from the start on an iPhone. Very large text needs the room.
    private var pinned: Bool { !onMac && !textSize.isAccessibilitySize }
    private var start: some View {
        Button(action: finish) { Text("Cut my first video").font(.headline).foregroundStyle(Color.onWalnut).frame(maxWidth: .infinity, minHeight: 34) }.mainButton().controlSize(.large)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    LivelyBeaver(act: .hello, height: shortPhone ? 76 : 110)
                    Wordmark(size: 24)
                    Text("Keep the line.\nCut the rest.").font(.display(.title))
                    Text("You filmed it. Now comes the part you put off.").font(.headline)
                    Text("LineCut reads what you said and finds the pauses, ums and retakes, so you never face a blank timeline. Switch to Cut to see it.")
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("Sample", selection: $edited) {
                            Text("Original").tag(false)
                            Text("Cut").tag(true)
                        }.pickerStyle(.segmented)
                        Text("Um, let’s…").strikethrough(edited).foregroundStyle(edited ? Color.muted : Color.ink)
                        Text("Let’s walk through")
                        Button(!edited ? "2s pause" : keepPause ? "Remove 2s pause" : "Restore 2s pause") { keepPause.toggle() }
                            .plainButton().disabled(!edited)
                        Text("the new studio.")
                        Text(edited ? (keepPause ? "0:06" : "0:04") : "0:08").monospacedDigit().foregroundStyle(Color.brass)
                    }.font(.headline).padding(18).card(24)
                    Text("Anything it takes out, you can put back with a \(onMac ? "click" : "tap"). Your videos stay on this \(thisDevice).")
                    if !pinned { start }
                }.padding(24)
            }.backdrop()
            .safeAreaInset(edge: .bottom) { if pinned { start.padding(.horizontal, 24).padding(.vertical, 10).fadesPage() } }
            .toolbar { Button("Skip", action: finish) }
        }
    }
}

struct PreferencesView: View {
    let replay: () -> Void
    @Binding var credits: Bool
    @Binding var toStorage: Bool
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(Library.self) private var library
    @AppStorage("speechLanguage") private var language = "en-US"
    @AppStorage("cameraGrid") private var grid = false
    @AppStorage(HeldKeys.listKey) private var showsKeyList = true
    @AppStorage(Usual.onKey) private var usual = true
    @AppStorage(Notices.key) private var notices = true
    @AppStorage(Notices.waitingKey) private var waiting = false
    /// The setting the system said no to.
    @State private var refused = ""
    @State private var breathing = false
    @State private var storage: [UUID: Int64] = [:]
    @State private var removing: Project?

    var body: some View { ScrollViewReader { page($0) } }

    /// A setting that needs the system's yes. Without it, the switch goes back and says why.
    private func notice(_ isOn: Binding<Bool>, _ key: String, _ name: String, _ detail: String) -> some View {
        Toggle(isOn: isOn) {
            Text(name)
            Text(refused == key ? "Turn on notifications for LineCut in your \(thisDevice)'s Settings first." : detail).font(.footnote).foregroundStyle(Color.muted)
        }
        .onChange(of: isOn.wrappedValue) { _, on in
            guard on else { return }
            Task { if await Notices.allowed() { refused = "" } else { (refused, isOn.wrappedValue) = (key, false) } }
        }
    }

    private func page(_ list: ScrollViewProxy) -> some View {
        List {
            Section {
                LookPicker(named: true).padding(.vertical, 4)
            } header: { Text("Appearance").foregroundStyle(Color.muted) }
            .listRowBackground(Color.frost)
            Section {
                Toggle(isOn: $usual) {
                    Text("Start with my usual style")
                    Text("New projects use the captions and pause length of your last finished video.").font(.footnote).foregroundStyle(Color.muted)
                }
                if onMac {
                    Toggle(isOn: $showsKeyList) {
                        Text("Shortcut list")
                        Text("Hold ⌘, ⌥ or ⌃ to list shortcuts that have no button in sight. Buttons always show their own.").font(.footnote).foregroundStyle(Color.muted)
                    }
                }
                notice($notices, Notices.key, "Tell me when it's done", "A notification when long work finishes while you're in another app.")
                notice($waiting, Notices.waitingKey, "Remind me of an unfinished video", "One notification, a week after you last opened LineCut.")
                Toggle("Camera grid", isOn: $grid)
                if onMac { LanguagePicker(language: $language).pickerStyle(.menu) } else {
                    NavigationLink { LanguagePage(language: $language) } label: { LabeledContent("Language you speak") { Text(LanguagePicker.name(language)).foregroundStyle(Color.muted) } }
                }
                Button("Replay introduction", action: replay)
            } header: { Text("Preferences").foregroundStyle(Color.muted) } footer: { Text("The language is used for new imports. If this \(thisDevice) can't read it, LineCut still cuts the pauses.").foregroundStyle(Color.muted) }
            .listRowBackground(Color.frost)
            Section {
                Button { breathing = true } label: {
                    HStack(spacing: 12) {
                        Beaver(mood: .calm, height: 34).allowsHitTesting(false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Take a breather").foregroundStyle(Color.ink)
                            Text("15 quiet seconds with the beaver.").font(.footnote).foregroundStyle(Color.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .sheet(isPresented: $breathing) { BreatherView().sharing(library, compact: true) }
            }
            .listRowBackground(Color.frost)
            MembershipSection()
            Section {
                ForEach(library.projects.sorted { storage[$0.id, default: 0] > storage[$1.id, default: 0] }) { project in
                    HStack {
                        // Very large text needs the width for the name.
                        let line = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
                        line {
                            Text(project.title).fewLines(2).frame(maxWidth: .infinity, alignment: .leading)
                            if let bytes = storage[project.id] {
                                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)).foregroundStyle(.secondary)
                            }
                        }
                        Button { removing = project } label: { Image(systemName: "trash").frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
                            .buttonStyle(.borderless).foregroundStyle(Color.muted).accessibilityLabel("Delete \(project.title)")
                    }
                }
                if library.projects.isEmpty { Text("No projects yet") }
            } header: { Text("Project storage on this \(thisDevice)").foregroundStyle(lit ? Color.brass : Color.muted).id("storage") }
            .listRowBackground(lit ? Color.brassSoft : Color.frost)
            // Small on purpose: a license asks for it, and nobody needs it to edit.
            Section {
                Button { credits = true } label: { Text("Licenses").font(.caption).foregroundStyle(Color.muted).frame(minHeight: onMac ? 24 : 44).contentShape(.rect) }
                    .buttonStyle(.plain).frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        .task(id: toStorage) {
            guard toStorage else { return }
            // The list has to be on the page first.
            try? await Task.sleep(for: .seconds(0.15))
            withAnimation(still ? nil : .easeInOut(duration: 0.3)) { list.scrollTo("storage", anchor: .top); lit = true }
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(still ? nil : .easeOut(duration: 0.5)) { lit = false }
            toStorage = false
        }
        .rowButtons().contentMargins(.top, onMac ? 20 : 0, for: .scrollContent).scrollContentBackground(.hidden).tint(Color.brass).readable(760, along: 1180).backdrop()
        .task(id: library.projects.map(\.id)) {
            let sizes = await library.sizes()
            if !Task.isCancelled { storage = sizes }
        }
        .asksToDelete($removing, library.delete)
    }
}

extension View {
    /// Asks before a cut is deleted, by name and with Cancel in sight. A bubble could point at another cut.
    func asksToDelete(_ cut: Binding<Project?>, _ delete: @escaping (Project) -> Void) -> some View {
        popup { $0.alert("Delete this cut?", isPresented: Binding(get: { cut.wrappedValue != nil }, set: { if !$0 { cut.wrappedValue = nil } }), presenting: cut.wrappedValue) { one in
            Button("Delete", role: .destructive) { delete(one) }
            Button("Cancel", role: .cancel) {}
        } message: { one in Text("“\(one.title)” and your edits are removed. A video from Photos stays there, but one filmed in LineCut may have no other copy.") } }
    }
}

private struct LanguagePicker: View {
    @Binding var language: String
    static func name(_ code: String) -> String { Locale.current.localizedString(forIdentifier: code) ?? code }
    var body: some View {
        Picker("Language you speak", selection: $language) {
            ForEach(["en-US", "en-GB", "en-IN", "es-ES", "fr-FR", "de-DE", "it-IT", "pt-BR", "hi-IN", "ta-IN", "ja-JP", "zh-CN", "ko-KR"], id: \.self) { Text(Self.name($0)).tag($0) }
        }
    }
}

/// The languages on a page of their own on iPhone. The page the system makes for a picker is gray.
private struct LanguagePage: View {
    @Binding var language: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List { LanguagePicker(language: $language).pickerStyle(.inline).labelsHidden().listRowBackground(Color.frost) }
            .glassForm().backdrop()
            .navigationTitle("Language you speak").navigationBarTitleDisplayMode(.inline)
            .onChange(of: language) { dismiss() }
    }
}

/// The model that colors black and white photos, with its license and notice.
struct AcknowledgementsView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("DDColor").font(.headline)
                    Text("A free, open model that adds color to black and white pictures.").font(.subheadline)
                    Text("Colorize runs DDColor-tiny on this \(thisDevice). Kang, Yang, Ouyang, Ren, Li and Xie, ICCV 2023. Apache License 2.0.").font(.subheadline).foregroundStyle(Color.muted)
                }
                .padding(.vertical, onMac ? 6 : 0).accessibilityElement(children: .combine)
            }
            .listRowBackground(Color.frost)
            Section {
                DisclosureGroup("Notice") { Text(Self.text("DDColor-NOTICE")).font(.footnote).textSelection(.enabled).padding(.vertical, onMac ? 6 : 0) }
                DisclosureGroup("License") { Text(Self.text("DDColor-LICENSE")).font(.footnote).textSelection(.enabled).padding(.vertical, onMac ? 6 : 0) }
            }
            .listRowBackground(Color.frost)
        }
        .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).foregroundStyle(Color.ink).readable(760).background(Color.paper).containerBackground(Color.paper, for: .navigation).navigationTitle("Licenses").navigationBarTitleDisplayMode(.inline)
    }

    private static func text(_ name: String) -> String {
        Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "This text is missing from the app."
    }
}
