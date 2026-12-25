import AVFoundation
import PhotosUI
import SwiftUI
import KeelCore

enum Workspace: String, CaseIterable {
    case home = "Home", projects = "Projects", camera = "Film", batch = "Multi", profile = "You"
    var icon: String {
        switch self {
        case .home: "house"
        case .camera: "video.fill"
        case .projects: "play.rectangle"
        case .batch: "square.3.layers.3d"
        case .profile: "person"
        }
    }
}

struct WorkspaceBar: View {
    @Binding var selection: Workspace
    let busy: Bool
    let record: () -> Void
    @Namespace private var marks
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Workspace.allCases, id: \.self) { item in
                Button {
                    if item == .camera { record() } else { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { selection = item } }
                } label: {
                    if item == .camera {
                        Image(systemName: item.icon).font(.title3).foregroundStyle(.white)
                            .frame(width: 54, height: 54).background { GlassBead() }
                            .frame(maxWidth: .infinity).contentShape(.rect)
                    } else {
                        VStack(spacing: 3) {
                            Image(systemName: item.icon).symbolVariant(selection == item ? .fill : .none).font(.body.weight(.semibold)).frame(height: 24)
                            Text(item.rawValue).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background { if selection == item { Capsule().fill(Color.chosen.shadow(.inner(color: .black.opacity(0.16), radius: 3, y: 1.5))).overlay { Capsule().strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }.matchedGeometryEffect(id: "tab", in: marks) } }
                        .contentShape(.rect)
                    }
                }
                .disabled(busy && item == .camera)
                .foregroundStyle(selection == item ? Color.brass : Color.ink)
                .buttonStyle(.plain)
                .accessibilityLabel(item == .camera ? "Film a take" : item.rawValue)
                .accessibilityAddTraits(selection == item ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Label(item.rawValue, systemImage: item.icon) }
            }
        }.padding(5)
            .controlSurface(.regular.tint(Color.glaze).interactive(), in: .capsule)
            .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.08), .white.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1).allowsHitTesting(false) }
            .frame(maxWidth: onMac ? 560 : .infinity)
            .padding(.horizontal, 20).padding(.bottom, onMac ? 14 : 4)
            // Labels stop growing here so all five fit. Holding a button shows it large.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// A drop of ember glass: light caught at the top, color pooled at the foot, a glow under it.
/// Drawn, because real glass can't sit on the glass of the bar.
private struct GlassBead: View {
    var body: some View {
        Circle().fill(LinearGradient(colors: [Color(red: 0.96, green: 0.47, blue: 0.20), Color(red: 0.86, green: 0.30, blue: 0.06)], startPoint: .top, endPoint: .bottom))
            .overlay { Circle().fill(RadialGradient(colors: [Color(red: 1, green: 0.70, blue: 0.42).opacity(0.7), .clear], center: .init(x: 0.5, y: 1.05), startRadius: 0, endRadius: 32)) }
            .overlay(alignment: .top) { Ellipse().fill(LinearGradient(colors: [.white.opacity(0.62), .white.opacity(0)], startPoint: .top, endPoint: .bottom)).frame(width: 40, height: 24).blur(radius: 1.5).padding(.top, 2) }
            .overlay { Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.12), .white.opacity(0.45)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
            .overlay { Circle().fill(.clear.shadow(.inner(color: Color(red: 0.45, green: 0.10, blue: 0).opacity(0.45), radius: 5, y: -4))) }
            .background { Circle().fill(Color(red: 0.50, green: 0.13, blue: 0.02)).offset(y: 3) }
            .shadow(color: Color(red: 0.95, green: 0.42, blue: 0.14).opacity(0.45), radius: 10, y: 5)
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
    @State private var pictures: [UUID: Picture] = [:]

    struct Picture { let image: UIImage; let length: Double }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Result", selection: $together) {
                        Text("Separate").tag(false)
                        Text("Combine").tag(true)
                    }.pickerStyle(.segmented)
                    Text(together ? "Make one editable project in this order, up to 60 minutes total." : "Make one editable project per clip, up to 60 minutes each.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Drag to reorder") {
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
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }.onMove { clips.move(fromOffsets: $0, toOffset: $1) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle("Arrange clips")
            .task { for clip in clips where pictures[clip.id] == nil && !Task.isCancelled { pictures[clip.id] = await Self.picture(clip.item) } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Import") { start(together) } }
            }
        }
    }
}

extension ArrangeView {
    /// One small frame and the length. The copy Photos hands over is removed straight away.
    static func picture(_ item: PhotosPickerItem) async -> Picture {
        let blank = Picture(image: UIImage(systemName: "film") ?? UIImage(), length: 0)
        guard let url = try? await PickedVideo.load(item)() else { return blank }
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    WaveMark(height: 54).fixedSize()
                    Text("Keep the story.\nChoose the cuts.").font(.display(.title))
                    Text("Try a sample transcript. Switch versions to see what a tighter edit removes.")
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
                    Text("Import up to 10 videos. In the editor, tap a crossed-out word to restore it or compare the cut with the original.")
                    Button(action: finish) { Text("Start editing").font(.headline).foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 34) }.mainButton().controlSize(.large)
                }.padding(24)
            }.backdrop()
            .toolbar { Button("Skip", action: finish) }
        }
    }
}

struct PreferencesView: View {
    let replay: () -> Void
    @Environment(Library.self) private var library
    @AppStorage("speechLanguage") private var language = "en-US"
    @AppStorage("cameraGrid") private var grid = false
    @AppStorage(Appearance.key) private var look = Appearance.light
    @State private var storage: [UUID: Int64] = [:]
    @State private var removing: Project?

    var body: some View {
        List {
            Section {
                Picker("Appearance", selection: $look) { ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().padding(.vertical, 4)
            } header: { Text("Appearance").foregroundStyle(Color.muted) }
            .listRowBackground(Color.frost)
            Section {
                Toggle("Camera grid", isOn: $grid)
                Picker("Language you speak", selection: $language) {
                    ForEach(["en-US", "en-GB", "en-IN", "es-ES", "fr-FR", "de-DE", "it-IT", "pt-BR", "hi-IN", "ta-IN", "ja-JP", "zh-CN", "ko-KR"], id: \.self) { code in
                        Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
                    }
                }
                .pickerStyle(.navigationLink)
                Button("Replay introduction", action: replay)
            } header: { Text("Preferences").foregroundStyle(Color.muted) } footer: { Text("The language is used for new imports. If this \(thisDevice) can't read it, CapAI still cuts the pauses.").foregroundStyle(Color.muted) }
            .listRowBackground(Color.frost)
            MembershipSection()
            Section {
                ForEach(library.projects.sorted { storage[$0.id, default: 0] > storage[$1.id, default: 0] }) { project in
                    HStack {
                        Text(project.title).lineLimit(2)
                        Spacer()
                        if let bytes = storage[project.id] {
                            Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)).foregroundStyle(.secondary)
                        }
                        Button("Delete \(project.title)", systemImage: "trash") { removing = project }
                            .buttonStyle(.borderless).labelStyle(.iconOnly).foregroundStyle(Color.muted).frame(minWidth: 44, minHeight: 44)
                    }
                }
                if library.projects.isEmpty { Text("No projects yet") }
            } header: { Text("Project storage on this \(thisDevice)").foregroundStyle(Color.muted) }
            .listRowBackground(Color.frost)
            Section { NavigationLink("Acknowledgements") { AcknowledgementsView() } }.listRowBackground(Color.frost)
        }
        .scrollContentBackground(.hidden).tint(Color.brass).readable(760).backdrop()
        .task(id: library.projects.map(\.id)) {
            let sizes = await library.sizes()
            if !Task.isCancelled { storage = sizes }
        }
        .confirmationDialog("Delete project and its local media?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { project in
            Button("Delete " + project.title, role: .destructive) { library.delete(project) }
        } message: { _ in Text("Recordings made in CapAI may have no other copy.") }
    }
}

/// The model that colors black and white photos, with its license and notice.
private struct AcknowledgementsView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("DDColor").font(.headline)
                    Text("Colorize runs DDColor-tiny on this \(thisDevice). Kang, Yang, Ouyang, Ren, Li and Xie, ICCV 2023. Apache License 2.0.").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Section("Notice") { Text(Self.text("DDColor-NOTICE")).font(.footnote).textSelection(.enabled) }
            Section("License") { Text(Self.text("DDColor-LICENSE")).font(.footnote).textSelection(.enabled) }
        }
        .scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle("Acknowledgements").navigationBarTitleDisplayMode(.inline)
    }

    private static func text(_ name: String) -> String {
        Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "This text is missing from the app."
    }
}
