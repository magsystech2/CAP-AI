import AVFoundation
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

/// One photo or video chosen for a template, copied and ready.
struct TemplateItem: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let isPhoto: Bool
    let picture: UIImage
    var length = 0.0

    static func load(_ item: PhotosPickerItem) async -> TemplateItem? {
        // A Live Photo offers both, and counts as a photo.
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .image) || $0.conforms(to: .livePhoto) }) {
            guard let photo = try? await item.loadTransferable(type: PickedPhoto.self) else { return nil }
            guard let small = await UIImage(contentsOfFile: photo.url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 300, height: 300)) else { try? FileManager.default.removeItem(at: photo.url); return nil }
            return TemplateItem(url: photo.url, isPhoto: true, picture: small)
        }
        guard let url = try? await PickedVideo.load(item)() else { return nil }
        let asset = AVURLAsset(url: url), maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 300, height: 300)
        guard let info = try? await Media.info(asset), let frame = try? await maker.image(at: CMTime(seconds: info.duration / 2, preferredTimescale: 600)).image else { try? FileManager.default.removeItem(at: url); return nil }
        return TemplateItem(url: url, isPhoto: false, picture: UIImage(cgImage: frame), length: info.duration)
    }
}

/// Which template to open. None shows them all.
struct TemplateChoice: Identifiable { let id = UUID(); var template: Template? }

struct TemplateOrder { var template: Template; var texts: [String]; var items: [TemplateItem]; var sound: Bool }

struct TemplatesSheet: View {
    let make: (TemplateOrder) -> Void
    @State private var path: [Template]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    init(first: Template?, make: @escaping (TemplateOrder) -> Void) {
        self.make = make
        _path = State(initialValue: first.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    grid(Template.allCases.filter { $0.move == nil })
                    VStack(alignment: .leading, spacing: 2) {
                        Text("One photo, in motion").font(.title2.bold()).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                        Text("From TrendFrame").font(.subheadline).foregroundStyle(Color.muted)
                    }
                    .padding(.top, 10)
                    grid(Template.allCases.filter { $0.move != nil })
                    Label("Free, no watermark, and made on this iPhone.", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted)
                }
                .padding(20)
            }
            .background(Color.paper)
            .navigationTitle("Templates")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(for: Template.self) { TemplatePage(template: $0, make: make) }
        }
        .presentationDragIndicator(.visible)
    }

    private func grid(_ templates: [Template]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 20) {
            ForEach(templates) { template in
                NavigationLink(value: template) {
                    VStack(alignment: .leading, spacing: 4) {
                        TemplatePreview(template: template).padding(.bottom, 4)
                        Text(template.title).font(.headline).foregroundStyle(Color.ink)
                        Text(template.detail).font(.subheadline).foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                    }
                    .contentShape(.rect).accessibilityElement(children: .combine)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// The sample, playing in a loop. With Reduce Motion it is a still.
struct TemplatePreview: View {
    let template: Template
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Color.ink.aspectRatio(9 / 16, contentMode: .fit)
            .overlay { if let image = Self.picture(template) { Image(uiImage: image).resizable().scaledToFill() } }
            .overlay { if !still, let url = Bundle.main.url(forResource: "template-\(template.rawValue)", withExtension: "mp4") { Loop(url: url) } }
            .clipShape(.rect(cornerRadius: 18)).accessibilityHidden(true)
    }
    static func picture(_ template: Template) -> UIImage? { UIImage(named: "template-\(template.rawValue).jpg") }

    private struct Loop: UIViewRepresentable {
        let url: URL
        final class Screen: UIView {
            override class var layerClass: AnyClass { AVPlayerLayer.self }
            let player = AVQueuePlayer()
            var looper: AVPlayerLooper?
            override func didMoveToWindow() { if window == nil { player.pause() } else { player.play() } }
        }
        func makeUIView(context: Context) -> Screen {
            let screen = Screen()
            screen.player.isMuted = true
            screen.player.preventsDisplaySleepDuringVideoPlayback = false
            screen.looper = AVPlayerLooper(player: screen.player, templateItem: AVPlayerItem(url: url))
            (screen.layer as? AVPlayerLayer)?.player = screen.player
            (screen.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
            return screen
        }
        func updateUIView(_ screen: Screen, context: Context) {}
        static func dismantleUIView(_ screen: Screen, coordinator: ()) { screen.player.pause(); screen.looper?.disableLooping() }
    }
}

private struct TemplatePage: View {
    let template: Template
    let make: (TemplateOrder) -> Void
    @State private var texts: [String]
    @State private var picks: [PhotosPickerItem] = []
    @State private var items: [TemplateItem] = []
    @State private var loading: Task<Void, Never>?
    @State private var missing = 0
    @State private var sound = false
    @State private var handedOver = false

    init(template: Template, make: @escaping (TemplateOrder) -> Void) {
        self.template = template
        self.make = make
        _texts = State(initialValue: template.lines.map(\.text))
    }

    private var spots: Int { template.room(texts) }

    var body: some View {
        Form {
            Section {
                TemplatePreview(template: template).frame(maxWidth: 190).frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            Section {
                if !items.isEmpty { strip }
                PhotosPicker(selection: $picks, maxSelectionCount: template == .bigWords ? 10 : spots, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                    HStack {
                        Label(items.isEmpty ? "Choose photos and videos" : "Choose again", systemImage: "photo.on.rectangle.angled")
                        if loading != nil { Spacer(); ProgressView() }
                    }
                    .frame(minHeight: 32)
                }
                .disabled(loading != nil)
            } header: { Text("Photos and videos") } footer: { Text(count) }
            Section {
                ForEach(template.lines.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.lines[index].prompt).font(.caption).foregroundStyle(Color.muted)
                        TextField(template.lines[index].prompt, text: $texts[index]).submitLabel(.done)
                    }
                    .accessibilityElement(children: .contain)
                }
            } header: { Text("Words") } footer: { Text(template == .bigWords ? "Each word gets a picture of its own." : "Leave a line empty to skip it.") }
            if items.contains(where: { !$0.isPhoto }) {
                Section { Toggle("Keep the sound of your videos", isOn: $sound) } footer: { Text("You can add your own music in the editor.") }
            }
        }
        .scrollContentBackground(.hidden).background(Color.paper)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(template.title).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button {
                handedOver = true
                make(TemplateOrder(template: template, texts: texts, items: items, sound: sound))
            } label: { Text("Make video").font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 34) }
                .buttonStyle(.borderedProminent).disabled(items.isEmpty || loading != nil)
                .padding(.horizontal, 20).padding(.vertical, 10).background(Color.paper, ignoresSafeAreaEdges: .bottom)
        }
        .onChange(of: picks) { _, now in if !now.isEmpty { load(now) } }
        .onDisappear { if !handedOver { loading?.cancel(); clear() } }
    }

    private var count: String {
        var text = spots == 1 ? "Uses one." : "Uses up to \(spots)."
        if !items.isEmpty, items.count < spots { text = "\(items.count) of \(spots) chosen. They repeat to fill the rest." }
        if items.count > spots { text = spots == 1 ? "Only the first one is used." : "Only the first \(spots) fit." }
        if items.count > 1 { text += " Tap a picture to move or remove it." }
        if missing > 0 { text += " \(missing) couldn't be opened." }
        return text
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Menu {
                        if index > 0 { Button("Move earlier", systemImage: "arrow.left") { withAnimation { items.swapAt(index, index - 1) } } }
                        if index + 1 < items.count { Button("Move later", systemImage: "arrow.right") { withAnimation { items.swapAt(index, index + 1) } } }
                        Button("Remove", systemImage: "trash", role: .destructive) { try? FileManager.default.removeItem(at: item.url); withAnimation { items.removeAll { $0.id == item.id } } }
                    } label: {
                        Image(uiImage: item.picture).resizable().scaledToFill().frame(width: 66, height: 88).clipShape(.rect(cornerRadius: 10))
                            .overlay(alignment: .bottomTrailing) { if !item.isPhoto { Image(systemName: "video.fill").font(.caption2).foregroundStyle(.white).padding(5).background(.black.opacity(0.55), in: .circle).padding(4) } }
                            .opacity(index < spots ? 1 : 0.35)
                    }
                    .accessibilityLabel("\(item.isPhoto ? "Photo" : "Video") \(index + 1) of \(items.count)")
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func load(_ picks: [PhotosPickerItem]) {
        clear()
        missing = 0
        loading = Task {
            for pick in picks {
                guard !Task.isCancelled else { break }
                let item = await TemplateItem.load(pick)
                // The page can close while a large video is still being copied.
                if Task.isCancelled { if let item { try? FileManager.default.removeItem(at: item.url) }; break }
                if let item { items.append(item) } else { missing += 1 }
            }
            loading = nil
            self.picks = []
        }
    }

    private func clear() {
        for item in items { try? FileManager.default.removeItem(at: item.url) }
        items = []
    }
}
