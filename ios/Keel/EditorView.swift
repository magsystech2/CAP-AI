import AVFoundation
import KeelCore
import SwiftUI

struct EditorView: View {
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var details = false
    @State private var model: EditorModel
    @State private var fixing: Word?
    @State private var fixedText = ""
    @State private var tool: Tool?
    @State private var advanced = false
    @State private var reviewCut = false
    @State private var showsExport = false
    @State private var fullScreen = false
    @State private var rereading: Task<Void, Never>?

    init(project: Project, library: Library, initial: Tool? = nil) {
        _model = State(initialValue: EditorModel(project: project, library: library))
        _tool = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            if vertical == .compact {
                HStack(spacing: 8) {
                    preview.frame(maxWidth: .infinity)
                    VStack(spacing: 0) { controls; transcript }.frame(maxWidth: .infinity)
                }
            } else {
                player
                controls
                transcript
            }
        }
        .background(Color.paper)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Version", selection: $model.showsCut) {
                    Text("Cut").tag(true)
                    Text("Original").tag(false)
                }
                .pickerStyle(.segmented).frame(maxWidth: 152)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Quality check") { model.pause(); reviewCut = true }
                    Button("Save to Photos or share") { model.pause(); showsExport = true }
                    Button("Platform presets and split files") { model.pause(); advanced = true }
                } label: { Text("Export").font(.subheadline.bold()).fixedSize() }
            }
        }
        .onAppear { model.open() }
        .onDisappear { model.close(); rereading?.cancel() }
        .safeAreaInset(edge: .bottom, spacing: 0) { tools }
        .sheet(item: $tool, onDismiss: { model.placing = nil }) { tool in
            Group {
                switch tool {
                case .assist: EditConversation(model: model)
                case .shorts: destination { StoryStudio(model: model) }
                case .layers: destination { LayerTools(model: model) }
                case .motion: MotionTools(model: model)
                case .studio: StudioSheet(model: model)
                case .scenes: SceneSheet(model: model)
                case .brief: BriefSheet(model: model)
                case .length: LengthSheet(model: model)
                case .captions: CaptionSheet(model: model)
                case .text: OverlaySheet(model: model)
                case .sound: SoundSheet(model: model)
                case .look: LookSheet(model: model)
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationContentInteraction(.scrolls) // keeps the preview in sight; the grabber still makes it taller
        }
        .fullScreenCover(isPresented: $fullScreen) { FullPreview(model: model) }
        .sheet(isPresented: $advanced) { OutputView(model: model) }
        .sheet(isPresented: $reviewCut) {
            NavigationStack { ReviewTools(model: model).toolbar { Button("Done") { reviewCut = false } } }
        }
        .sheet(isPresented: $showsExport, onDismiss: { if case .working = model.export { model.cancelExport() } }) { ExportSheet(model: model) }
        .alert("Fix this word", isPresented: .constant(fixing != nil), presenting: fixing) { word in
            TextField("Word", text: $fixedText)
            Button("Save") {
                let text = fixedText.trimmingCharacters(in: .whitespacesAndNewlines)
                model.change { $0.fixed[word.id] = text.isEmpty || text == word.text ? nil : text }
                fixing = nil
            }
            Button("Cancel", role: .cancel) { fixing = nil }
        } message: { _ in Text("This changes the caption only. The cut stays the same.") }
    }

    private func destination<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack { content().navigationBarTitleDisplayMode(.inline).toolbar { Button("Done") { tool = nil } } }
    }

    enum Tool: String, CaseIterable, Identifiable {
        case assist, scenes, captions, sound, layers, text, shorts, motion, look, length, brief, studio
        var id: Self { self }
        var title: String {
            switch self {
            case .assist: "AI edit"
            case .shorts: "Make Shorts"
            case .motion: "Framing & transitions"
            case .studio: "All studio tools"
            default: rawValue.capitalized
            }
        }
        var icon: String {
            switch self {
            case .assist: "sparkles"
            case .studio: "square.grid.2x2"
            case .layers: "square.3.layers.3d"
            case .shorts: "film.stack"
            case .motion: "viewfinder"
            case .scenes: "rectangle.stack"
            case .brief: "checklist"
            case .length: "timer"
            case .captions: "captions.bubble"
            case .text: "textformat"
            case .sound: "waveform"
            case .look: "slider.horizontal.3"
            }
        }
    }

    private func open(_ item: Tool) {
        model.pause()
        model.showsCut = true
        tool = item
    }

    private func dockIcon(_ title: String, _ symbol: String, accent: Bool = false) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(height: 23)
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(accent ? Color.brass : Color.ink)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(accent ? Color.brassSoft : Color.clear, in: .rect(cornerRadius: 15))
        .contentShape(.rect)
    }

    private var tools: some View {
        HStack(spacing: 2) {
            ForEach(Tool.allCases.prefix(4)) { item in
                Button { open(item) } label: { dockIcon(item.title, item.icon, accent: item == .assist) }
            }
            Menu {
                ForEach(Tool.allCases.dropFirst(4)) { item in
                    Button(item.title, systemImage: item.icon) { open(item) }
                }
                Divider()
                Picker("Pauses", selection: Binding(get: { model.edits.tightness }, set: { level in model.change { $0.tightness = level } })) {
                    Text("Keep longer pauses").tag(Tightness.loose)
                    Text("Natural").tag(Tightness.standard)
                    Text("Tight").tag(Tightness.tight)
                }
            } label: { dockIcon("More", "ellipsis") }
        }.buttonStyle(.plain).padding(8).background(.ultraThinMaterial)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var player: some View {
        preview.containerRelativeFrame(.vertical) { height, _ in height * 0.36 }
    }

    private var preview: some View {
        Color.black.overlay { screen }.overlay(alignment: .bottomTrailing) { icon("Full screen", "arrow.up.left.and.arrow.down.right") { fullScreen = true }.foregroundStyle(.white).background(.black.opacity(0.48), in: Circle()).padding(8) }
    }

    private var screen: some View {
        ZStack {
            PlayerLayer(player: model.player)
            if let problem = model.problem {
                Text(problem).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center).padding(24)
            }
        }
        .overlay { placer }
        .aspectRatio(model.frame.width / model.frame.height, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 16))
        .contentShape(.rect)
        .onTapGesture { model.toggle() }
        .accessibilityElement()
        .accessibilityLabel("Video preview")
        .accessibilityAddTraits(.isButton)
    }

    /// A handle over the text or sticker being placed. Dragging anywhere on the picture moves it.
    @ViewBuilder private var placer: some View {
        if let id = model.placing, let overlay = model.project.overlays.first(where: { $0.id == id }) {
            GeometryReader { box in
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.footnote.weight(.bold)).foregroundStyle(Color.ink)
                    .padding(7).background(.black.opacity(0.85), in: .circle)
                    .position(x: overlay.x * box.size.width, y: overlay.y * box.size.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                        model.update("place") { project in
                            guard let index = project.overlays.firstIndex(where: { $0.id == id }) else { return }
                            project.overlays[index].x = min(0.95, max(0.05, drag.location.x / box.size.width))
                            project.overlays[index].y = min(0.95, max(0.05, drag.location.y / box.size.height))
                        }
                    })
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                icon("Undo", "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo)
                icon("Redo", "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo)
                Spacer(minLength: 0)
                Button { model.toggle() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .foregroundStyle(Color.paper).frame(width: 38, height: 38)
                        .background(Color.ink, in: Circle()).frame(width: 48, height: 48)
                }.accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                Spacer(minLength: 0)
                icon("Split here", "scissors") { model.split() }.disabled(!model.canSplit)
                icon("Layers", "square.3.layers.3d") { open(.layers) }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 8)
            Timeline(model: model, openOverlay: { model.pause(); model.placing = $0; tool = .text }, openSound: { tool = .sound })
        }
        .padding(.bottom, 8)
        // Bigger than this and the controls push the transcript off the screen. The words still grow fully.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func icon(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: action).labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
    }

    private var transcript: some View {
        let kept = model.kept
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    DisclosureGroup(isExpanded: $details) {
                        receipt
                        Text("Tap a word to cut or restore it. Hold to split or lock.").font(.footnote).foregroundStyle(Color.muted)
                    } label: {
                        HStack {
                            Text("Transcript").font(.headline)
                            Spacer()
                            Text(clock(model.cutLength)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                        }
                    }
                    if let note, details || !model.project.hasTranscript { notice(note) }
                    ForEach(model.lines) { line in
                        FlowLayout {
                            ForEach(line.words) { chip($0, kept: kept.contains($0.id)) }
                        }
                        .id(line.id)
                    }
                }
                .padding(16)
            }
            .background(Color.surface)
            .clipShape(.rect(topLeadingRadius: 20, topTrailingRadius: 20))
            .onChange(of: currentLine) { _, line in
                guard model.isPlaying || model.scrubbing, let line else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo(line, anchor: .center) }
            }
        }
    }

    @ViewBuilder private var receipt: some View {
        let removed = model.project.removed
        if !removed.isEmpty {
            Text("Removed " + removed.map(\.text).joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.muted)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { putBacks(removed) }
                VStack(alignment: .leading, spacing: 0) { putBacks(removed) }
            }
        }
    }

    private func putBacks(_ removed: [Removed]) -> some View {
        ForEach(removed, id: \.reason) { item in
            Button("Put \(item.reason.rawValue)s back") { model.update { $0.putBack(item.reason) } }
                .buttonStyle(.plain).font(.subheadline.weight(.medium)).foregroundStyle(Color.brass)
                .fixedSize().frame(minHeight: 44).contentShape(.rect)
        }
    }

    private var currentLine: Int? {
        guard let current = model.current else { return nil }
        return model.lines.first { $0.words.contains { $0.id == current } }?.id
    }

    private var note: String? {
        if model.project.take.isQuiet { return "No talking in this video, so CapAI left it whole. You can still tap a quiet part to cut it." }
        if !model.project.hasTranscript { return "Pauses only. CapAI couldn't read the words in this video." }
        if !model.project.take.hasWords { return "No clear speech found. You can still trim the pauses." }
        if model.project.take.soundsUnclear {
            return "This doesn't sound like one person talking clearly. Some words may be wrong, so check them before you export."
        }
        if !model.project.hearsFillers { return "Filler detection is unavailable for this language or speech model." }
        return nil
    }

    private func notice(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.bubble").font(.subheadline)
            if !model.project.hasTranscript, !model.project.take.isQuiet {
                Button(rereading == nil ? "Try reading again" : "Reading…") {
                    rereading = Task { await model.readAgain(); rereading = nil }
                }
                .disabled(rereading != nil)
                .fontWeight(.medium).foregroundStyle(Color.brass)
                .frame(minHeight: 44)
            }
        }
        .foregroundStyle(Color.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brassSoft, in: .rect(cornerRadius: 14))
    }

    private func chip(_ word: Word, kept: Bool) -> some View {
        WordChip(word: word, text: model.edits.text(word).isEmpty ? word.text : model.edits.text(word), kept: kept, locked: model.edits.locked.contains(word.id),
                 playing: model.current == word.id) {
            model.change { $0.toggle(word, kept: kept) }
        }
        .contextMenu {
            Button("Play from here", systemImage: "play") { model.play(from: word) }
            if !model.lines.contains(where: { $0.id == word.id }) {
                Button("Start a new scene here", systemImage: "square.split.2x1") { model.update { $0.split(at: word.id) } }
            }
            if word.kind == .word {
                Button("Fix word", systemImage: "pencil") { fixedText = model.edits.text(word); fixing = word }
            }
            if model.edits.locked.contains(word.id) {
                Button("Unlock", systemImage: "lock.open") { model.change { $0.locked.remove(word.id) } }
            } else {
                Button(word.kind == .word ? "Lock, never cut" : "Lock this shot", systemImage: "lock") { model.change { $0.locked.insert(word.id) } }
            }
        }
    }
}

struct WordChip: View {
    let word: Word
    let text: String
    let kept: Bool
    let locked: Bool
    let playing: Bool
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 3) {
                if locked { Image(systemName: "lock.fill").font(.caption2) }
                Text(shown)
                    .font(word.kind == .word ? .body : .footnote.monospacedDigit())
                    .strikethrough(!kept, color: .brass)
            }
            .foregroundStyle(playing ? Color.surface : kept ? Color.ink : Color.muted)
            .padding(.horizontal, word.kind == .word ? 4 : 8)
            .padding(.vertical, 4)
            .background(playing ? Color.ink : locked ? Color.brassSoft : word.kind == .word ? .clear : Color.paper, in: .rect(cornerRadius: 7))
            .frame(minWidth: 30, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityValue((kept ? "Kept" : "Cut") + (locked ? ", locked" : ""))
        .accessibilityHint(locked ? "Hold to unlock" : kept ? "Cuts it" : "Puts it back")
    }

    private var shown: String {
        switch word.kind {
        case .word: text
        case .pause: String(format: word.auto == .shot ? "shot %.1fs" : "%.1fs", word.length)
        case .sound: String(format: "sound %.1fs", word.length)
        }
    }

    private var spoken: String {
        switch word.kind {
        case .word: text + (word.auto == .filler ? ", filler" : word.auto == .retake ? ", retake" : "")
        case .pause: String(format: word.auto == .shot ? "Product shot, %.1f seconds" : "Pause, %.1f seconds", word.length)
        case .sound: String(format: "Sound without words, %.1f seconds", word.length)
        }
    }
}

struct FlowLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: place(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let spots = place(subviews, width: bounds.width).spots
        for (view, spot) in zip(subviews, spots) {
            view.place(at: CGPoint(x: bounds.minX + spot.x, y: bounds.minY + spot.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func place(_ views: Subviews, width: CGFloat) -> (spots: [CGPoint], height: CGFloat) {
        var spots: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += row; row = 0 }
            spots.append(CGPoint(x: x, y: y))
            x += size.width + 1
            row = max(row, size.height)
        }
        return (spots, y + row)
    }
}

struct PlayerLayer: UIViewRepresentable {
    let player: AVPlayer
    final class Host: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self } }
    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.backgroundColor = .black
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }
    func updateUIView(_ view: Host, context: Context) {}
}
