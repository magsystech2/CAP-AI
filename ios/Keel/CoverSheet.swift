import KeelCore
import SwiftUI

/// Picks a frame, puts a title on it and saves the picture.
struct CoverSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var cover: Cover
    @State private var source: (video: CutVideo, plan: CutPlan)?
    @State private var time = 0.0
    @State private var frame: CGImage?
    @State private var shown: CGImage?
    @State private var strip: [CGImage] = []
    @State private var problem: String?
    @State private var result: EditorModel.CoverResult?
    @State private var saving = false
    /// What the bars and the keyboard leave of the page.
    @State private var page = CGSize.zero
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    init(model: EditorModel) {
        self.model = model
        _cover = State(initialValue: model.project.cover ?? Cover(at: model.sourceTime))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    picture
                    // The title is easier to place with the picture right above the keyboard.
                    if source != nil, onMac || !typing { film }
                    titleTools
                }
                .padding(20)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { page = $0 }
            .scrollDismissesKeyboard(.interactively)
            .backdrop()
            .safeAreaInset(edge: .bottom) { if !typing { actions } }
            .navigationTitle("Cover").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            }
        }
        .task { await open() }
        .task(id: time) { await pick() }
        .task(id: cover) { await paint() }
        .onChange(of: cover) { _, _ in forget() }
        .onDisappear { forget() }
        .sensoryFeedback(trigger: result) { _, now in now?.inPhotos == .saved ? .success : nil }
    }

    // MARK: Picture

    private var shape: Double { shown.map { Double($0.width) / Double($0.height) } ?? model.frame.width / model.frame.height }

    /// Leaves the frames and the title in sight, on a small iPhone too.
    private var height: Double {
        guard page.height > 0 else { return 380 }
        let most = onMac ? 380 : min(380, max(typing ? 130 : 200, page.height - (typing ? 142 : 270)))
        return min(most, (page.width - 40) / shape)
    }

    private var picture: some View {
        Color.clear
            .aspectRatio(shape, contentMode: .fit)
            .overlay {
                if let shown { Image(decorative: shown, scale: 1).resizable() }
                else if let problem { Text(problem).font(.callout).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding() }
                else { ProgressView() }
            }
            .overlay {
                GeometryReader { box in
                    Color.clear.contentShape(.rect).gesture(DragGesture(minimumDistance: 4).onChanged { drag in
                        guard !cover.title.text.isEmpty else { return }
                        cover.title.x = min(0.95, max(0.05, drag.location.x / box.size.width))
                        cover.title.y = min(0.95, max(0.05, drag.location.y / box.size.height))
                    }, including: cover.title.text.isEmpty ? .subviews : .all)
                }
            }
            .clipShape(.rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
            .frame(height: height).animation(still ? nil : .snappy(duration: 0.25), value: height)
            .accessibilityElement().accessibilityLabel(cover.title.text.isEmpty ? "Cover preview" : "Cover preview with the title \(cover.title.text)").accessibilityAddTraits(.isImage)
    }

    private var film: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(strip.indices, id: \.self) { i in
                    Color.clear.frame(maxWidth: .infinity).frame(height: 50).overlay { Image(decorative: strip[i], scale: 1).resizable().scaledToFill() }.clipped()
                }
            }
            .frame(height: 50).background(Color.hairline).clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
            Slider(value: $time, in: 0...max(0.1, (source?.video.duration ?? 1) - 0.05)).accessibilityLabel("Frame").accessibilityValue(clock(time))
            Text("Slide to pick a frame").font(.footnote).foregroundStyle(Color.muted)
        }
    }

    private var titleTools: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Title", text: $cover.title.text, prompt: Text("Add a title").foregroundStyle(Color.muted))
                .font(.title3.weight(.semibold)).foregroundStyle(Color.ink).focused($typing).submitLabel(.done)
                .padding(14).background(Color.lift, in: .rect(cornerRadius: 12))
            if !cover.title.text.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Tint.allCases) { tint in
                            Button { cover.title.color = tint } label: {
                                Circle().fill(Color(red: tint.rgb.0, green: tint.rgb.1, blue: tint.rgb.2)).frame(width: 30, height: 30)
                                    .overlay { Circle().strokeBorder(Color.hairline, lineWidth: 1) }
                                    .padding(4).overlay { if cover.title.color == tint { Circle().strokeBorder(Color.brass, lineWidth: 2.5) } }
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .quietButton(22).accessibilityLabel(tint.rawValue.capitalized).accessibilityAddTraits(cover.title.color == tint ? .isSelected : [])
                        }
                    }
                }
                LabeledContent("Font") { Picker("Font", selection: $cover.title.face) { ForEach(Face.allCases) { Text($0.rawValue.capitalized).tag($0) } } }
                LabeledContent("Behind the text") { Picker("Behind the text", selection: $cover.title.back) { ForEach(Back.allCases.filter { $0 != .photo }) { Text($0.rawValue.capitalized).tag($0) } } }
                Dial(title: "Size", value: cover.title.size, range: 0.06...0.28, shown: "\(Int((cover.title.size * 100).rounded()))") { cover.title.size = $0 }
                Text("Drag the title on the picture to move it.").font(.footnote).foregroundStyle(Color.muted)
            }
        }
        .foregroundStyle(Color.ink)
        .padding(16).card()
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if let result { Text(note(result.inPhotos)).font(.footnote).foregroundStyle(Color.muted) }
            HStack(spacing: 10) {
                if let result { ShareLink(item: result.url) { Label("Share", systemImage: "square.and.arrow.up").frame(minHeight: 34) }.plainButton() }
                if result?.inPhotos != .saved {
                    Button { save() } label: { Text(saving ? "Saving…" : "Save to Photos").frame(minHeight: 34) }.plainButton().disabled(shown == nil || saving)
                }
                Button { model.keep(cover); dismiss() } label: { Text("Use cover").frame(maxWidth: .infinity, minHeight: 34) }.mainButton().disabled(shown == nil || saving)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .controlSize(.large)
            if onMac, let result { SaveToFolder(url: result.url) }
        }
        .floatingBar()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func note(_ result: Library.InPhotos) -> String {
        let instead = onMac ? "Save the picture to a folder instead." : "Share the picture instead."
        return switch result {
        case .saved: "Saved to Photos."
        case .failed: "Photos couldn't save it. Free up space and try again. \(instead)"
        case .notTried, .notAllowed: "LineCut can't add to Photos. \(instead)"
        }
    }

    // MARK: Work

    private func open() async {
        guard source == nil else { return }
        do {
            let made = try await CutVideo.bare(model.project, folder: model.folder)
            source = made
            time = min(made.plan.output(at: cover.at), max(0, made.video.duration - 0.05))
            await pick()
            for i in 0..<8 {
                guard !Task.isCancelled else { return }
                let at = made.video.duration * (Double(i) + 0.5) / 8
                if let image = try? await made.video.frame(at: at, within: 0.5) { strip.append(Self.small(image, 160)) }
            }
        } catch { if !Task.isCancelled { problem = "This video can't be read right now." } }
    }

    private func pick() async {
        guard let source else { return }
        // Waits for the finger to rest, so a quick slide doesn't pile up work.
        if frame != nil { try? await Task.sleep(for: .milliseconds(60)) }
        guard !Task.isCancelled, let image = try? await source.video.frame(at: time), !Task.isCancelled else { return }
        frame = image
        cover.at = source.plan.source(at: time)
        await paint()
    }

    private func paint() async {
        guard let frame else { return }
        let cover = cover
        let image = await Task.detached(priority: .userInitiated) { cover.paint(on: frame) }.value
        if !Task.isCancelled { shown = image }
    }

    private func save() {
        saving = true
        Task {
            await pick() // whatever the finger did last
            if let shown { result = await model.save(cover, picture: shown, small: Self.small(shown, 400)) }
            if result == nil { problem = "That didn't save. Check your storage." }
            saving = false
        }
    }

    private func forget() { if let result { ProjectStore.removeExport(result.url); self.result = nil } }

    private static func small(_ image: CGImage, _ longest: Double) -> CGImage {
        let scale = min(1, longest / Double(max(image.width, image.height)))
        let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size)) }.cgImage ?? image
    }
}
