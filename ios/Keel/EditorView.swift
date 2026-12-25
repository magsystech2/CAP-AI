import AVFoundation
import AVKit
import KeelCore
import SwiftUI

struct EditorView: View {
    @State private var model: EditorModel
    @State private var fixing: Word?
    @State private var fixedText = ""
    @State private var tool: Tool?
    @State private var advanced = false
    @State private var comparing = false
    @State private var reviewCut = false
    @State private var showsExport = false
    @State private var fullScreen = false
    @State private var afterExport: ExportSheet.Next?
    @AppStorage("hint.words") private var knowsWords = false

    /// What the person came for. It counts until that screen closes.
    @State private var start: EditorStart?
    @State private var showsCover = false
    @State private var byHand: Bool
    @State private var inspectorVisible: Bool
    @State private var timelineScale = 44.0

    /// Leaves the editor where it isn't part of a stack of pages.
    private let back: (() -> Void)?

    init(project: Project, library: Library, start: EditorStart? = nil, back: (() -> Void)? = nil) {
        self.back = back
        _start = State(initialValue: start)
        switch start {
        case .tool(let tool): _tool = State(initialValue: tool)
        case .describe, .shorts: _tool = State(initialValue: .studio)
        case .speed, .background: _tool = State(initialValue: .look)
        case .cover: _showsCover = State(initialValue: true)
        case .check: _reviewCut = State(initialValue: true)
        case .play, nil: break
        }
        // With nothing cut and nothing to read, the timeline is the better place to start.
        _inspectorVisible = State(initialValue: onMac && project.deferredSpeech != true && (project.template != nil || project.take.hasWords))
        _byHand = State(initialValue: project.removed.isEmpty || project.template != nil)
        _model = State(initialValue: EditorModel(project: project, library: library))
    }

    var body: some View {
        Group {
            if onMac { desk } else {
                VStack(spacing: 0) {
                    player
                    controls
                    if byHand { handHint } else { transcript }
                }
            }
        }
        .backdrop()
        .focusedSceneValue(\.editor, model)
        .focusedSceneValue(\.export, { model.pause(); showsExport = true })
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(onMac ? .hidden : .automatic, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Version", selection: $model.showsCut) {
                    Text("Cut").tag(true)
                    Text("Original").tag(false)
                }
                .pickerStyle(.segmented).frame(width: 190)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.pause(); showsExport = true } label: { Text("Export").fontWeight(.semibold).foregroundStyle(.white) }
                    .buttonStyle(.glassProminent).tint(Color(red: 0.80, green: 0.29, blue: 0.08))
            }
        }
        .onAppear {
            model.open()
            // A new template shows itself straight away.
            if start == .play { start = nil; model.toggle() }
        }
        .onDisappear { model.close() }
        .confirmationDialog("The words are ready", isPresented: Binding(get: { model.newWords != nil }, set: { if !$0 { model.answer(useNewWords: false) } }), titleVisibility: .visible) {
            Button("Use the words") { model.answer(useNewWords: true) }
            Button("Keep my cuts", role: .cancel) { model.answer(useNewWords: false) }
        } message: { Text("Your cuts were made without them, so they start over. Text, sound and style stay. You can undo this.") }
        .alert("The words weren't read", isPresented: Binding(get: { model.readingNote != nil && tool == nil }, set: { if !$0 { model.readingNote = nil } })) { Button("OK") {} } message: { Text(model.readingNote ?? "") }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !onMac { tools } }
        .onChange(of: tool) { _, now in if onMac && now == nil { leaveTool() } }
        .onChange(of: model.project.deferredSpeech) { before, after in
            if onMac && before == true && after != true && model.project.take.hasWords { inspectorVisible = true }
        }
        .sheet(item: onMac ? .constant(nil) : $tool, onDismiss: leaveTool) { tool in
            page(tool)
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationContentInteraction(.scrolls) // keeps the preview in sight; the grabber still makes it taller
        }
        .fullScreenCover(isPresented: $fullScreen) { FullPreview(model: model).sharing(model.library) }
        .sheet(isPresented: $showsCover) { CoverSheet(model: model).interactiveDismissDisabled().sharing(model.library) }
        .sheet(isPresented: $comparing) { CutComparison(model: model).sharing(model.library) }
        .sheet(isPresented: $advanced) { OutputView(model: model).sharing(model.library) }
        .sheet(isPresented: $reviewCut) {
            NavigationStack { ReviewTools(model: model).toolbar { Button("Done") { reviewCut = false } } }.sharing(model.library)
        }
        .sheet(isPresented: $showsExport, onDismiss: {
            if case .working = model.export { model.cancelExport() }
            switch afterExport {
            case .check: reviewCut = true
            case .files: advanced = true
            case nil: break
            }
            afterExport = nil
        }) { ExportSheet(model: model) { afterExport = $0; showsExport = false } }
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

    private func leaveTool() { model.placing = nil; start = nil; model.readingNote = nil }

    @ViewBuilder private func page(_ tool: Tool) -> some View {
        switch tool {
        case .studio: StudioSheet(model: model, focus: start)
        case .scenes: SceneSheet(model: model)
        case .brief: BriefSheet(model: model)
        case .length: LengthSheet(model: model)
        case .captions: CaptionSheet(model: model)
        case .text: OverlaySheet(model: model)
        case .sound: SoundSheet(model: model)
        case .look: LookSheet(model: model, focus: start)
        }
    }

    private var desk: some View {
        VStack(spacing: 12) {
            desktopHeader
            HStack(spacing: 14) {
                VStack(spacing: 6) {
                    Color.black.overlay { screen }.clipShape(.rect(cornerRadius: 16))
                    transport
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if inspectorVisible || tool != nil {
                    inspector
                        .frame(minWidth: 320, idealWidth: 380, maxWidth: 420, maxHeight: .infinity)
                        .card(18)
                }
            }
            VStack(spacing: 8) {
                desktopTools
                Divider()
                timeline
            }
            .padding(.horizontal, 14).padding(.vertical, 10).card(18)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .foregroundStyle(Color.ink)
        .background(Color.paper.opacity(0.84))
    }

    private var desktopHeader: some View {
        HStack(spacing: 12) {
            Button { back?() } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36).contentShape(.rect)
            }
            .keyboardShortcut("[").accessibilityLabel("Back").help("Back")
            VStack(alignment: .leading, spacing: 2) {
                Text(model.project.title).font(.headline).lineLimit(1).truncationMode(.middle)
                if model.library.unsaved.contains(model.project.id) {
                    Label("Unsaved edits", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.brass)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Version", selection: $model.showsCut) {
                Text("Original").tag(false)
                Text("Cut").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 184)
            HStack(spacing: 14) {
                if model.project.deferredSpeech != true && model.project.template == nil {
                    Button("Compare") { model.pause(); comparing = true }.help("Compare three cuts")
                }
                Button {
                    if tool != nil { tool = nil; inspectorVisible = false }
                    else { inspectorVisible.toggle() }
                } label: {
                    Image(systemName: "sidebar.right").frame(width: 32, height: 36).contentShape(.rect)
                }
                .accessibilityLabel(inspectorVisible || tool != nil ? "Hide inspector" : "Show inspector")
                .help(inspectorVisible || tool != nil ? "Hide inspector" : "Show inspector")
                Button { model.pause(); showsExport = true } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .font(.headline).foregroundStyle(.white).padding(.horizontal, 20)
                        .frame(height: 40).background(Color(red: 0.72, green: 0.23, blue: 0.05), in: .capsule)
                }.help("Export the edited video (⌘E)")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var inspector: some View {
        if let tool {
            page(tool).environment(\.closePanel) { self.tool = nil }.id(tool)
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text(model.project.template == nil ? "Transcript" : "Scenes")
                        .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { openTool(.studio) } label: {
                        Label("AI Studio", systemImage: "sparkles").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.brass).padding(.horizontal, 12).frame(height: 34)
                            .background(Color.brassSoft, in: .capsule)
                    }.buttonStyle(.plain)
                }.padding(14)
                Divider()
                if model.project.template != nil {
                    Spacer()
                    Button("Arrange scenes") { openTool(.scenes) }.plainButton()
                    Text("Choose Text to change the words on screen.").font(.callout)
                        .foregroundStyle(Color.muted).multilineTextAlignment(.center).padding()
                    Spacer()
                } else if !model.project.take.hasWords && model.project.deferredSpeech != true && model.problem == nil {
                    ContentUnavailableView("No transcript", systemImage: "waveform",
                                           description: Text("Use the timeline to trim clips or add text."))
                } else {
                    transcript
                }
            }
        }
    }

    private func openTool(_ item: Tool) {
        model.pause()
        if tool != nil && tool != item { leaveTool() }
        inspectorVisible = true
        tool = item
    }

    private func desktopTool(_ item: Tool) -> some View {
        Button { openTool(item) } label: {
            Label(item.rawValue.capitalized, systemImage: item.icon)
                .foregroundStyle(tool == item ? Color.brass : Color.ink)
                .padding(.horizontal, 10).frame(height: 34)
                .background(tool == item ? Color.brassSoft : .clear, in: .capsule)
                .contentShape(.rect)
        }
        .accessibilityAddTraits(tool == item ? .isSelected : [])
    }

    private var desktopTools: some View {
        HStack(spacing: 10) {
            Text("Timeline").font(.headline).accessibilityAddTraits(.isHeader)
            Divider().frame(height: 22).padding(.horizontal, 4)
            Button("Split", systemImage: "square.split.2x1") { model.split() }
                .disabled(!model.canSplit).help("Split at the playhead (⌘B)")
            Button("Remove", systemImage: "trash") { model.removeScene() }
                .disabled(model.removableScene == nil)
            desktopTool(.text)
            desktopTool(.sound)
            desktopTool(.captions)
            Menu {
                ForEach([Tool.look, .scenes, .length, .brief], id: \.self) { item in
                    Button(item.rawValue.capitalized, systemImage: item.icon) { openTool(item) }
                }
                Button("Cover", systemImage: "photo.badge.plus") { model.pause(); showsCover = true }
                if model.project.deferredSpeech != true && model.project.template == nil {
                    tightness { Label("Pauses", systemImage: "scissors") }
                }
            } label: { Label("More", systemImage: "ellipsis.circle") }
            .flatMenu()
            Spacer(minLength: 0)
            desktopTool(.studio)
            Divider().frame(height: 20)
            Button { timelineScale = max(8, timelineScale / 1.5) } label: {
                Image(systemName: "minus.magnifyingglass").frame(width: 30, height: 32)
            }.accessibilityLabel("Zoom out").help("Zoom out").disabled(timelineScale <= 8)
            Button { timelineScale = min(240, timelineScale * 1.5) } label: {
                Image(systemName: "plus.magnifyingglass").frame(width: 30, height: 32)
            }.accessibilityLabel("Zoom in").help("Zoom in").disabled(timelineScale >= 240)
        }
        .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).buttonStyle(.plain)
    }

    enum Tool: String, CaseIterable, Identifiable {
        case studio, captions, text, sound, look, scenes, length, brief
        var id: Self { self }
        var icon: String {
            switch self {
            case .studio: "sparkles"
            case .scenes: "rectangle.stack"; case .brief: "checklist"; case .length: "timer"; case .captions: "captions.bubble"
            case .text: "textformat"; case .sound: "music.note"; case .look: "slider.horizontal.3"
            }
        }
    }

    private var tools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                if byHand {
                    Button { model.split() } label: { ToolTile(title: "Split", symbol: "square.split.2x1") }.buttonStyle(.plain).disabled(!model.canSplit)
                    Button { model.removeScene() } label: { ToolTile(title: "Remove", symbol: "trash") }.buttonStyle(.plain).disabled(model.removableScene == nil)
                }
                if model.project.deferredSpeech != true && model.project.template == nil {
                    Button { model.pause(); comparing = true } label: {
                        ToolTile(title: "Compare", symbol: "rectangle.stack")
                    }.buttonStyle(.plain).accessibilityLabel("Compare three cuts")
                    if byHand { tightness { ToolTile(title: "Pauses", symbol: "scissors") } }
                }
                ForEach(Tool.allCases) { item in
                    Button { tool = item } label: {
                        ToolTile(title: item.rawValue.capitalized, symbol: item.icon, tint: item == .studio ? .brass : .ink)
                    }
                    .buttonStyle(.plain)
                }
                Button { model.pause(); showsCover = true } label: { ToolTile(title: "Cover", symbol: "photo.badge.plus") }.buttonStyle(.plain)
            }
        }
        .contentMargins(.horizontal, 10, for: .scrollContent)
        .foregroundStyle(Color.ink)
        .padding(.vertical, 5)
        .clipShape(.rect(cornerRadius: 30))
        .controlSurface(.regular.tint(Color.glaze), in: .rect(cornerRadius: 30))
        .padding(.horizontal, 12).padding(.top, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var player: some View {
        Group {
            if byHand { Color.clear.frame(maxHeight: .infinity) }
            else { Color.clear.containerRelativeFrame(.vertical) { height, _ in height * 0.32 } }
        }.overlay { screen }.padding(.vertical, 4)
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
        .framed(14)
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
                    .font(.footnote.weight(.bold)).foregroundStyle(.white)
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

    private var playbackTime: some View {
        let elapsed = clock(model.time)
        let total = clock(model.length)
        return ViewThatFits(in: .horizontal) {
            Text("\(elapsed) / \(total)").fixedSize()
            VStack(alignment: .leading, spacing: 0) {
                Text(elapsed)
                Text(total).foregroundStyle(Color.muted)
            }
        }
        .font(.footnote.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback time")
        .accessibilityValue("\(elapsed) of \(total)")
    }

    private var transport: some View {
        // Equal side columns reserve space for Play even when the time wraps.
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    icon("Full screen", "arrow.up.left.and.arrow.down.right") { fullScreen = true }
                        .controlSurface(.regular.interactive(), in: .circle)
                    playbackTime
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.toggle() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2).contentTransition(.symbolEffect(.replace))
                        .frame(width: 54, height: 54).contentShape(.circle)
                }
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                .controlSurface(.regular.interactive(), in: .circle)
                HStack(spacing: 0) {
                    icon("Undo", "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo)
                    icon("Redo", "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo)
                }
                .padding(.horizontal, 4).controlSurface(.regular.interactive(), in: .capsule)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .buttonStyle(.plain).foregroundStyle(Color.ink)
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var hasVisibleLanes: Bool {
        model.showsCut && (!model.project.overlays.isEmpty || !model.project.sounds.isEmpty)
    }

    private var timeline: some View {
        Timeline(model: model, scale: $timelineScale, openOverlay: { id in
            model.pause()
            if onMac { openTool(.text) } else { tool = .text }
            model.placing = id
        }, openSound: {
            if onMac { openTool(.sound) } else { tool = .sound }
        }, tall: onMac ? hasVisibleLanes : byHand, addText: {
            if onMac { openTool(.text) } else { model.pause(); tool = .text }
        })
    }

    private var controls: some View {
        VStack(spacing: 4) {
            transport
            Picker("Edit by", selection: $byHand) { Text("Words").tag(false); Text("Timeline").tag(true) }
                .pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 6)
            timeline
        }
        .padding(.bottom, 8)
        // Bigger than this and the controls push the transcript off the screen. The words still grow fully.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var handHint: some View {
        Text(model.project.template != nil ? "Tap Text to change the words, or Scenes to reorder the pictures." : "Split before and after a part, then remove it. Tap a number on the film to put that cut back.")
            .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(.horizontal, 24)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private struct ToolTile: View {
        let title: String
        let symbol: String
        var tint = Color.ink
        @Environment(\.isEnabled) private var on
        var body: some View {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3.weight(.medium)).frame(height: 24).foregroundStyle(tint)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .opacity(on ? 1 : 0.4)
            .padding(.horizontal, 5).frame(minWidth: 68, minHeight: 60).contentShape(.rect)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
        }
    }

    private func tightness(@ViewBuilder _ label: () -> some View) -> some View {
        Menu {
            Picker("Tightness", selection: Binding(get: { model.edits.tightness }, set: { level in model.change { $0.tightness = level } })) {
                Text("Loose, keeps more air").tag(Tightness.loose)
                Text("Standard").tag(Tightness.standard)
                Text("Tight, shortest pauses").tag(Tightness.tight)
            }
        } label: { label() }
        .flatMenu()
        .accessibilityLabel("Pauses, \(model.edits.tightness.rawValue)")
    }

    private func icon(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(.rect)
        }.accessibilityLabel(name)
    }

    private var transcript: some View {
        let kept = model.kept
        return ScrollViewReader { scroll in
            ScrollView {
                if model.project.deferredSpeech == true { ReadWords(model: model).padding(16) } else { LazyVStack(alignment: .leading, spacing: 10) {
                    summary
                    if let note { notice(note) }
                    if !knowsWords {
                        Label(onMac ? "Click a word to cut it or put it back. Right-click it for more." : "Tap a word to cut it or put it back. Hold it for more.", systemImage: "hand.tap")
                            .font(.footnote).foregroundStyle(Color.muted)
                    }
                    ForEach(model.lines) { line in
                        FlowLayout {
                            // A sliver left where a cut fell inside a word is too short to work with.
                            ForEach(line.words.filter { $0.kind != .sound || $0.length >= 0.1 }) { chip($0, kept: kept.contains($0.id)) }
                        }
                        .id(line.id)
                    }
                }
                .padding(16) }
            }
            .background { if !onMac { UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).fill(Color.frost).ignoresSafeArea(edges: .bottom) } }
            .onChange(of: currentLine) { _, line in
                guard model.isPlaying || model.scrubbing, let line else { return }
                withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(line, anchor: .center) }
            }
        }
    }

    /// What the cut did, in two short lines so the words start high on the screen.
    private var summary: some View {
        let removed = model.project.removed
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(cutLine(model.project)).font(.display(.headline)).foregroundStyle(Color.ink)
                    .contentTransition(.numericText())
                if !removed.isEmpty {
                    Text("Removed " + removed.map(\.text).joined(separator: ", ")).font(.footnote).foregroundStyle(Color.muted)
                }
            }
            Spacer(minLength: 0)
            tightness { Image(systemName: "scissors").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).frame(width: 44, height: 44).background(Color.brassSoft, in: .circle) }
            if !removed.isEmpty {
                Menu("Put back") {
                    ForEach(removed, id: \.reason) { item in
                        Button(item.text) { model.update { $0.putBack(item.reason) } }
                    }
                }
                .flatMenu()
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.brass).fixedSize()
                .padding(.horizontal, 14).frame(minHeight: 44).background(Color.brassSoft, in: .capsule)
            }
        }
    }

    private var currentLine: Int? {
        guard let current = model.current else { return nil }
        return model.lines.first { $0.words.contains { $0.id == current } }?.id
    }

    private var note: String? {
        if model.project.template != nil { return "Made from a template. Tap Text to change the words." }
        if model.project.take.isQuiet { return "No talking in this video. Use Timeline to cut it by hand." }
        if !model.project.hasTranscript { return "Pauses only. CapAI couldn't read the words in this video." }
        if !model.project.take.hasWords { return "No clear speech found. You can still trim the pauses." }
        if model.project.take.soundsUnclear {
            return "The sound isn't clear, so check the words before you export."
        }
        if !model.project.hearsFillers { return "Filler detection is unavailable for this language or speech model." }
        return nil
    }

    private func notice(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.bubble").font(.footnote)
            if !model.project.hasTranscript, !model.project.take.isQuiet, model.project.template == nil {
                Button(model.isReading ? "Reading…" : "Try reading again") { model.startReading() }
                .disabled(model.isReading)
                .fontWeight(.medium).foregroundStyle(Color.brass)
                .frame(minHeight: 44)
            }
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brassSoft, in: .rect(cornerRadius: 12))
    }

    private func chip(_ word: Word, kept: Bool) -> some View {
        WordChip(word: word, text: model.edits.text(word).isEmpty ? word.text : model.edits.text(word), kept: kept, locked: model.edits.locked.contains(word.id),
                 playing: model.current == word.id) {
            model.change { $0.toggle(word, kept: kept) }
            knowsWords = true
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

/// Offers to read a video that was opened without its words. What needs them shows this first.
struct ReadWords: View {
    let model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The words haven't been read yet").font(.headline).foregroundStyle(Color.ink)
            Text("Captions and cutting by words need them. It happens on your \(thisDevice), you can keep editing, and your cuts stay as they are.")
                .font(.subheadline).foregroundStyle(Color.muted)
            if let note = model.readingNote { Label(note, systemImage: "exclamationmark.bubble").font(.footnote).foregroundStyle(Color.ink) }
            Button { model.startReading() } label: {
                HStack(spacing: 8) {
                    if model.isReading { ProgressView() }
                    Text(model.isReading ? model.readingStep : "Read the words").fontWeight(.semibold)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.borderless).foregroundStyle(Color.brass).disabled(model.isReading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            .background(playing ? Color.ink : locked ? Color.brassSoft : word.kind == .word ? .clear : Color.lift, in: .rect(cornerRadius: 7))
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

private struct CutComparison: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var version = CutVersion.balanced
    @State private var loaded: CutVersion?
    private var ready: Bool { loaded == version }
    @State private var failed = false
    @State private var player = AVPlayer()
    @State private var duration = 0.0

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Picker("Cut", selection: $version) {
                    ForEach(CutVersion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if failed {
                    ContentUnavailableView("Preview unavailable", systemImage: "film", description: Text("Check the source clips and try another cut."))
                } else if ready {
                    VideoPlayer(player: player).framed(18)
                    Text(clock(duration)).font(.display(.title2)).monospacedDigit().foregroundStyle(Color.ink)
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
                Text(detail).font(.subheadline).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                Button {
                    model.update { $0 = version.make(from: $0) }
                    model.showsCut = true
                    dismiss()
                } label: { Text("Use this cut").font(.headline).foregroundStyle(ready ? Color.white : Color.muted).frame(maxWidth: .infinity, minHeight: 34) }
                .mainButton().controlSize(.large).disabled(!ready)
            }
            .padding(20).backdrop()
            .navigationTitle("Compare cuts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task(id: version) {
            loaded = nil
            failed = false
            player.pause()
            player.replaceCurrentItem(with: nil)
            let project = version.make(from: model.project)
            let folder = model.folder
            do {
                let video = try await previewMovie(project, folder: folder)
                try Task.checkCancellation()
                duration = video.duration
                player.replaceCurrentItem(with: video.item())
                loaded = version
                player.play()
            } catch { if !Task.isCancelled { failed = true } }
        }
        .onDisappear { player.pause(); player.replaceCurrentItem(with: nil) }
    }

    /// False when each pause was kept or cut by hand, as in a manual edit. Those choices win in every version.
    private var changesPauses: Bool {
        abs(CutVersion.natural.make(from: model.project).plan.length - CutVersion.quick.make(from: model.project).plan.length) > 0.01
    }

    private var detail: String {
        guard changesPauses else {
            switch version {
            case .natural: return "Your pauses stay as they are. No zoom."
            case .balanced: return "Your pauses stay as they are. Smooth zoom."
            case .quick: return "Your pauses stay as they are. Punch zoom, and captions that pop."
            }
        }
        return switch version {
        case .natural: "Longer pauses and no zoom."
        case .balanced: "Standard pauses and smooth zoom."
        case .quick: "Shorter pauses and punch zoom. Spoken captions pop when enabled."
        }
    }
}

func previewMovie(_ project: Project, folder: URL) async throws -> CutVideo {
    let plan = project.plan
    return try await CutVideo.build(project, plan: plan, folder: folder,
        painter: CaptionPainter(project, plan: plan, folder: folder),
        finish: project.finish, sounds: project.sounds, shortSide: 540)
}
