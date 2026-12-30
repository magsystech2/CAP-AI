import AVFoundation
import AVKit
import KeelCore
import SwiftUI

struct EditorView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var model: EditorModel
    @State private var fixing: Word?
    @State private var fixedText = ""
    @State private var tool: Tool?
    /// How often Ask LineCut was asked for, so its field gets the cursor each time.
    @State private var asked = 0
    @State private var advanced = false
    @State private var comparing = false
    @State private var reviewCut = false
    @State private var showsExport = false
    @State private var fullScreen = false
    @State private var afterExport: ExportSheet.Next?
    @AppStorage("hint.words") private var knowsWords = false
    @AppStorage("hint.film") private var knowsFilm = false
    @State private var showsMore = false
    /// A small picture gives the words the room.
    @AppStorage("editor.smallPicture") private var small = false
    @State private var finding = ""
    @FocusState private var seeking: Bool
    @State private var muted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    /// What the person came for. It counts until that screen closes.
    @State private var start: EditorStart?
    @State private var showsCover = false
    @State private var byHand: Bool
    @State private var timelineScale = 44.0
    @State private var fitFilm = 0
    /// The list of the other tools is chosen beside the picture.
    @State private var listing = false
    @State private var showsKeys = false
    /// Tools shrink to icons beside a long read.
    @AppStorage("editor.foldedTools") private var folded = false
    @State private var macFilm = 64.0
    /// How large the picture is, to know what a tap on it met.
    @State private var pictureSize = CGSize.zero

    /// Leaves the editor where it isn't part of a stack of pages.
    private let back: (() -> Void)?

    init(project: Project, library: Library, start: EditorStart? = nil, back: (() -> Void)? = nil) {
        self.back = back
        _start = State(initialValue: start)
        switch start {
        case .tool(let tool): _tool = State(initialValue: tool)
        case .describe: _tool = State(initialValue: .ask)
        case .shorts: _tool = State(initialValue: .studio)
        case .speed, .background: _tool = State(initialValue: .look)
        case .cover: _showsCover = State(initialValue: true)
        case .check: _reviewCut = State(initialValue: true)
        case .play, nil: break
        }
        // The words come first wherever there are any.
        _byHand = State(initialValue: project.template != nil || project.deferredSpeech == true || project.take.isQuiet)
        _model = State(initialValue: EditorModel(project: project, library: library))
    }

    var body: some View {
        Group {
            if onMac { desk.sealed() } else { hand.sealed() }
        }
        .backdrop()
        .focusedSceneValue(\.editor, model)
        .focusedSceneValue(\.page, isClear ? actions : nil)
        .background { if onMac { PageKeys(isOn: isClear && !Typing.shared.isOn, keys: keys).accessibilityHidden(true) } }
        .sheet(isPresented: $showsKeys) { ShortcutsSheet() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(onMac ? .hidden : .automatic, for: .navigationBar)
        // The system's own back button can't ask first.
        .navigationBarBackButtonHidden(model.isAdding)
        .toolbar {
            if model.isAdding && !onMac { ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.left") { leave() } } }
            ToolbarItem(placement: .principal) {
                // The logo says nothing about which video is open.
                Wordmark(size: 19).dynamicTypeSize(.large).accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(model.project.title), \(Spoken.time(model.cutLength))").accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { finish() } label: { Text(finishTitle).font(.subheadline.weight(.semibold)).foregroundStyle(!model.holdsExport ? Color.onWalnut : Color.muted) }
                    .buttonStyle(.glassProminent).tint(Color.walnut).disabled(model.holdsExport).dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { fullScreen = true }
                    Button("Cover", systemImage: "photo.badge.plus") { model.pause(); showsCover = true }
                    if canCompare {
                        Button("Compare cuts", systemImage: "rectangle.split.3x1") { model.pause(); comparing = true }
                        Menu("Pauses", systemImage: "arrow.right.and.line.vertical.and.arrow.left") { tightnessPicker }
                    }
                }
            }
        }
        .onAppear {
            model.open()
            // A new template shows itself straight away.
            if start == .play { start = nil; model.toggle() }
        }
        .onDisappear { model.close() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            guard !onMac, model.isPlaying else { return }
            model.pause()
            Spoken.say("Paused at \(model.place)")
        }
        .saysOnReturn { model.isReading ? "Still reading the words" : nil }
        .onChange(of: model.project.deferredSpeech) { _, now in if now != true, !model.project.take.isQuiet { byHand = false } }
        .popup { $0.alert("The words are ready", isPresented: Binding(get: { model.newWords != nil }, set: { if !$0 { model.answer(with: nil) } }), presenting: model.newWords) { words in
            Button("Use the words") { model.answer(with: words) }.keyboardShortcut(.defaultAction)
            Button("Keep my cuts", role: .cancel) {}
        } message: { _ in Text("Your cuts were made without them, so they start over. Text, sound and style stay. You can undo this.") } }
        .popup { $0.alert(model.library.unfinished == .recording ? "Stop recording?" : "Stop adding the video?", isPresented: Binding(get: { model.library.leaving != nil }, set: { if !$0 { model.library.leaving = nil } }), presenting: model.library.leaving) { next in
            if model.library.unfinished == .recording {
                Button("Stop and keep it") { next() }.keyboardShortcut(.defaultAction)
                Button("Keep recording", role: .cancel) {}
            } else {
                Button("Stop adding", role: .destructive) { next() }
                Button("Stay here", role: .cancel) {}.keyboardShortcut(.defaultAction)
            }
        } message: { _ in Text(model.library.unfinished == .recording ? "What you've said so far stays in the project." : "LineCut is still reading it. If you leave now, it won't be added.") } }
        .popup { $0.alert("The video wasn't added", isPresented: Binding(get: { model.addingNote != nil && tool != .scenes }, set: { if !$0 { model.addingNote = nil } })) { Button("OK") {}.keyboardShortcut(.defaultAction) } message: { Text(model.addingNote ?? "") } }
        .popup { $0.alert("The words weren't read", isPresented: Binding(get: { model.readingNote != nil && tool == nil }, set: { if !$0 { model.readingNote = nil } })) { Button("OK") {}.keyboardShortcut(.defaultAction) } message: { Text(model.readingNote ?? "") } }
        .sealed()
        .safeAreaInset(edge: .bottom, spacing: 0) { if !onMac { playBar.sealed() } }
        .overlay(alignment: .bottomTrailing) { if !onMac && showsMore { toolPanel.sealed() } }
        .onChange(of: tool) { _, now in if onMac && now == nil { leaveTool() } }
        .sheet(item: onMac ? .constant(nil) : $tool, onDismiss: leaveTool) { tool in
            page(tool)
            // Very large, half the screen shows the request and hides the answer.
            .presentationDetents(tool == .ask && textSize.isAccessibilitySize ? [.large] : [.medium, .large])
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
            case .shorts: start = .shorts; openTool(.studio)
            case .cover: showsCover = true
            case .another: model.library.wantsAnother = true
            case nil: model.library.pauseForReview()
            }
            afterExport = nil
        }) { ExportSheet(model: model) { afterExport = $0; showsExport = false }.sharing(model.library, compact: true) }
        .popup { $0.alert("Fix this word", isPresented: .constant(fixing != nil), presenting: fixing) { word in
            TextField("Word", text: $fixedText)
            Button("Save") {
                let text = fixedText.trimmingCharacters(in: .whitespacesAndNewlines)
                model.change { $0.fixed[word.id] = text.isEmpty || text == word.text ? nil : text }
                fixing = nil
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { fixing = nil }
        } message: { _ in Text("This changes the caption only. The cut stays the same.") } }
    }

    /// Nothing lies over the editor.
    private var isClear: Bool { !showsKeys && !showsCover && !comparing && !advanced && !reviewCut && !showsExport && !fullScreen && fixing == nil && model.newWords == nil }
    private var canCompare: Bool { model.project.deferredSpeech != true && model.project.template == nil }

    private var actions: EditorActions {
        EditorActions(back: { leave() }, words: showWords, tool: { openTool($0) }, cover: { model.pause(); showsCover = true },
                      compare: canCompare ? { model.pause(); comparing = true } : nil, fullScreen: { fullScreen = true }, export: finish,
                      zoom: { timelineScale = min(240, max(8, timelineScale * $0)) }, fit: { fitFilm += 1 }, keys: { model.pause(); showsKeys = true },
                      find: showsWords ? { away { tool = nil; seeking = true } } : nil, cutLine: wordLine.map { line in { cut(line) } }, picture: showsWords ? { away { tool = nil; resize() } } : nil, addText: addText,
                      trim: { model.trim($0) }, sentence: wordLine != nil ? { if let word = model.wordHere { flipSentence(of: word) } } : nil,
                      mute: { muted.toggle(); model.player.isMuted = muted }, fold: { fold(!folded) }, shape: { let all = Finish.Shape.allCases; model.update { $0.finish.shape = all[((all.firstIndex(of: $0.finish.shape) ?? 0) + 1) % all.count] } },
                      pauses: canCompare ? { let all = Tightness.allCases; model.change { $0.tightness = all[((all.firstIndex(of: $0.tightness) ?? 0) + 1) % all.count] } } : nil,
                      pass: offersPass && !model.isPreviewing && !model.isReading && !model.needsReview ? { away { tool = nil; withAnimation(reduceMotion ? nil : .default) { model.previewPass() } } } : nil,
                      confirm: model.reviewAt != nil ? { withAnimation(reduceMotion ? nil : .default) { model.confirmReview() }; showsExport = true } : model.isPreviewing ? { withAnimation(reduceMotion ? nil : .default) { model.applyPass() } } : nil,
                      speed: { step in model.update("speed") { $0.finish.speed = min(2, max(0.5, $0.finish.speed + step)) } })
    }
    /// The line under the playhead, while the words are on screen.
    private var wordLine: EditorModel.Line? {
        guard showsWords, !model.isPreviewing, model.project.deferredSpeech != true, let line = model.lines.first(where: { $0.id == model.currentLine }), line.words.contains(where: { !model.edits.locked.contains($0.id) }) else { return nil }
        return line
    }
    private func flipSentence(of word: Word) { withAnimation(reduceMotion ? nil : .default) { model.flipSentence(of: word) } }
    private func cut(_ line: EditorModel.Line) { withAnimation(reduceMotion ? nil : .default) { model.cutLine(line, line.words.contains { model.kept.contains($0.id) }) } }
    /// Moving and cutting by words. A review has these keys while it is open.
    private var wordKeys: [KeyPress] {
        guard model.reviewAt == nil, wordLine != nil else { return [] }
        return [KeyPress(key: KeyPress.left, held: .alternate) { model.step(-1) }, KeyPress(key: KeyPress.right, held: .alternate) { model.step(1) },
                KeyPress(key: KeyPress.up, held: .alternate) { model.stepLine(-1) }, KeyPress(key: KeyPress.down, held: .alternate) { model.stepLine(1) },
                KeyPress(key: "\r", held: .alternate) { if let word = model.wordHere { model.change(by: .person) { $0.toggle(word, kept: model.kept.contains(word.id)) } } }]
    }
    private func showWords() { away { tool = nil } }
    /// Back to where the project was opened from.
    private func leave() { model.library.leave { if let back { back() } else { dismiss() } } }
    /// Leaves the open tool. A voiceover being recorded there isn't stopped without asking.
    private func away(_ next: @escaping () -> Void) { if model.library.unfinished == .recording { model.library.leaving = next } else { next() } }

    private var finishTitle: String { model.needsReview && model.reviewAt == nil ? "Review" : "Export" }
    /// Export, or first the review when LineCut has cut something nobody has looked at.
    private func finish() {
        model.pause()
        guard model.needsReview else { showsExport = true; return }
        (tool, byHand, finding) = (nil, false, "")
        withAnimation(reduceMotion ? nil : .default) { model.startReview() }
    }
    private var reviewKeys: [KeyPress] {
        guard let at = model.reviewAt, let item = model.reviewItem else { return [] }
        return [KeyPress(key: KeyPress.left, held: .alternate) { model.look(at: at - 1) }, KeyPress(key: KeyPress.right, held: .alternate) { model.look(at: at + 1) },
                KeyPress(key: "\r", held: .alternate) { model.flip(item) }, KeyPress(key: "h", held: .alternate) { model.hear(item) }]
    }

    /// Keys too short for the menu bar.
    private var keys: [KeyPress] { model.playKeys + reviewKeys + wordKeys + (tool == nil ? [] : [KeyPress(key: KeyPress.escape) { away { tool = nil } }]) }

    private func leaveTool() { model.placing = nil; start = nil; model.readingNote = nil; model.bare = false }

    @ViewBuilder private func page(_ tool: Tool) -> some View {
        switch tool {
        case .ask: AskSheet(model: model, called: asked, open: openTool)
        case .studio: StudioSheet(model: model, focus: start)
        case .scenes: SceneSheet(model: model)
        case .brief: BriefSheet(model: model)
        case .length: LengthSheet(model: model)
        case .captions: CaptionSheet(model: model)
        case .text: OverlaySheet(model: model)
        case .sound: SoundSheet(model: model)
        case .look: LookSheet(model: model, focus: start)
        case .layouts: LayoutSheet(model: model)
        case .brand: NavigationStack { CreatorProfiles(model: model).navigationBarTitleDisplayMode(.inline) }
        }
    }

    /// Words are worth a column of their own unless the video has none.
    private var showsWords: Bool { model.project.template == nil && (model.project.deferredSpeech == true || !model.project.take.isQuiet) }
    /// Tools change the picture, so it comes back while one is open.
    private var tucked: Bool { small && showsWords && tool == nil }

    /// The words on the left, the picture over the film in the middle, the tools on the right.
    private var desk: some View {
        VStack(spacing: 0) {
            desktopHeader.padding(.horizontal, 18).padding(.vertical, 10)
            Divider()
            GeometryReader { box in
                // Too narrow for three columns: a tool takes the place of the words while it is open.
                let wide = box.size.width >= 1160
                let words = showsWords && (wide || tool == nil)
                HStack(spacing: 14) {
                    if words {
                        if tucked { VStack(spacing: 14) { wordsColumn; film } }
                        else { wordsColumn.frame(width: max(340, box.size.width * 0.32)) }
                    }
                    if !words || !tucked { VStack(spacing: 14) { stage; film } }
                    if wide && !folded || tool != nil { inspector(wide: wide).frame(width: wide ? min(420, box.size.width * 0.28) : 330) } else { slimTools(wide: wide) }
                }
                .padding(14)
                .onChange(of: box.size.height, initial: true) { _, height in macFilm = min(112, max(64, (height * 0.13).rounded())) }
            }
        }
        .foregroundStyle(Color.ink)
    }

    private var film: some View {
        VStack(spacing: 8) {
            desktopTools
            timeline
        }
        .padding(14).card(14)
    }

    private var wordsColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
                    TextField("Search the words", text: $finding, prompt: Text("Search the words").foregroundStyle(Color.muted)).autocorrectionDisabled().focused($seeking)
                    if !finding.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { finding = "" }.labelStyle(.iconOnly).foregroundStyle(Color.muted)
                    }
                }
                .padding(.horizontal, 12).frame(height: 40)
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }.keyTag(finding.isEmpty ? "⌘F" : nil)
                icon(small ? "Show the picture" : "Hide the picture", small ? "rectangle.righthalf.inset.filled" : "rectangle") { resize() }
                    .keyTag("⌥⌘V", .foot).help(small ? "Show the picture (⌥⌘V)" : "Hide the picture, for more room to read (⌥⌘V)")
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 10)
            passBar.padding(.horizontal, 14).padding(.top, 10)
            transcript.frame(maxWidth: 820).frame(maxWidth: .infinity).overlay(alignment: .bottom) { CutSignal(model: model) }
            askBar.padding(.horizontal, 14).padding(.vertical, 10)
            if tucked { Divider(); deskTransport.padding(.top, 8) }
            Divider()
            HStack {
                let count = model.lines.reduce(0) { $0 + $1.words.count { $0.kind == .word && model.kept.contains($0.id) } }
                Text("\(count.formatted()) \(count == 1 ? "word" : "words")  ·  \(clock(model.cutLength))").monospacedDigit().foregroundStyle(Color.muted)
                Spacer(minLength: 0)
            }
            .font(.subheadline).padding(.horizontal, 16).frame(height: 42)
        }
        .quietButton().clipShape(.rect(cornerRadius: 14)).card(14)
    }

    /// The way to the assistant, always beside the words.
    @ViewBuilder private var askBar: some View {
        if model.project.template == nil {
            Button { openTool(.ask) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(Color.brass)
                    Text("Ask LineCut to change something").foregroundStyle(Color.muted).lineLimit(textSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .font(.callout).dynamicTypeSize(...DynamicTypeSize.accessibility3).padding(.horizontal, 14).frame(minHeight: 44)
                .background(Color.stage.opacity(0.55), in: .rect(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.brass.opacity(0.35), lineWidth: 1).allowsHitTesting(false) }.contentShape(.rect)
            }
            .quietButton(11).keyTag("⌘J").help("Say what to change, and see it first (⌘J)")
        }
    }

    /// Says what goes. Before the words are read, that is what most videos have.
    private var passName: String {
        let found = model.pass.map { Set($0.removed.map(\.reason)) } ?? [.pause, .filler]
        let names = [(Reason.pause, "pauses"), (.filler, "ums"), (.retake, "retakes")].filter { found.contains($0.0) }.map(\.1)
        return "Cut " + (names.count == 3 ? "pauses, ums and retakes" : names.isEmpty ? "what drags" : names.joined(separator: " and "))
    }
    private var offersPass: Bool { model.project.template == nil && (model.pass != nil || model.project.deferredSpeech == true) }

    /// One button makes the first cut, and shows it before anything goes.
    @ViewBuilder private var passBar: some View {
        if model.reviewAt != nil {
            CutReviewBar(model: model) { showsExport = true }
        } else if model.needsReview {
            Button { finish() } label: { passLabel("Review the cuts", "checklist") }
                .quietButton().keyTag("⌘E").help("Look at what LineCut cut. You can export after that").accessibilityHint("Steps through what LineCut cut. You can export after that")
        } else if let pass = model.pass, model.isPreviewing {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(clock(model.cutLength)) to \(clock(pass.length))").font(.display(.headline)).foregroundStyle(Color.ink).contentTransition(.numericText())
                    Text(pass.cuts.isEmpty ? "Nothing is marked." : "Takes out \(pass.removed.map(\.short).joined(separator: ", ")). \(onMac ? "Click" : "Tap") a marked word to leave it in.")
                        .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 10) {
                    Button { withAnimation(reduceMotion ? nil : .default) { model.cancelPass() } } label: {
                        Text("Not now").fontWeight(.medium).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: onMac ? 36 : 48)
                            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }.contentShape(.rect)
                    }
                    Button { withAnimation(reduceMotion ? nil : .default) { model.applyPass() } } label: { passLabel("Cut these", "scissors") }.keyTag("⌥⌘↩", .corner).disabled(pass.cuts.isEmpty).opacity(pass.cuts.isEmpty ? 0.5 : 1)
                }
            }
            .quietButton(11)
        } else if offersPass {
            Button { withAnimation(reduceMotion ? nil : .default) { model.previewPass() } } label: {
                if model.isReading { HStack(spacing: 8) { ProgressView().tint(Color.onWalnut); passLabel(model.readingStep, wide: false) }.frame(maxWidth: .infinity).background(Color.walnut, in: .rect(cornerRadius: 11)) }
                else if let pass = model.pass { passLabel("\(passName), −\(max(0.1, model.cutLength - pass.length).formatted(.number.precision(.fractionLength(1))))s", "scissors") }
                else { passLabel(passName, "scissors") }
            }
            .quietButton().keyTag("⌥⌘X").disabled(model.isReading)
            .help("Marks the pauses, ums and retakes, and cuts them when you say so")
            .accessibilityHint(model.pass == nil ? "Reads the words, then shows what it would cut" : "Shows what it would cut first")
        } else if let note = model.passNote {
            Text(note).font(.footnote).foregroundStyle(Color.muted).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func passLabel(_ text: String, _ symbol: String? = nil, wide: Bool = true) -> some View {
        let label = HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text)
        }
        .fontWeight(.semibold).foregroundStyle(Color.onWalnut).lineLimit(1).minimumScaleFactor(0.8).dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: onMac ? 36 : 48)
        return Group { if wide { label.solid(.rect(cornerRadius: 11)) } else { label } }.contentShape(.rect)
    }

    private func fold(_ small: Bool) { away { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { folded = small; tool = nil; listing = false } } }
    private func resize() { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { small.toggle() } }

    private var stage: some View {
        VStack(spacing: 0) {
            screen.frame(maxWidth: .infinity, maxHeight: .infinity).padding(14)
                .background(Color.stage)
            deskTransport.padding(.vertical, 8)
        }
        .clipShape(.rect(cornerRadius: 14)).card(14)
    }

    private var deskTransport: some View {
        VStack(spacing: 4) {
            Scrubber(model: model).padding(.horizontal, 6)
            HStack(spacing: 2) {
                Clock(model: model).font(.callout.monospacedDigit()).foregroundStyle(Color.muted).lineLimit(1).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                icon("Back 5 seconds", "gobackward.5") { model.seek(max(0, model.time - 5)) }.keyTag("⇧←", .foot).help("Back 5 seconds (⇧←)")
                Button { model.toggle() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.title3).foregroundStyle(Color.onWalnut)
                        .contentTransition(.symbolEffect(.replace)).frame(width: 42, height: 42).solid(.circle).contentShape(.circle)
                }
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play").keyTag("Space", .foot).help("Play or pause (Space)")
                icon("Forward 5 seconds", "goforward.5") { model.seek(min(model.length, model.time + 5)) }.keyTag("⇧→", .foot).help("Forward 5 seconds (⇧→)")
                HStack(spacing: 0) {
                    icon(muted ? "Sound on" : "Sound off", muted ? "speaker.slash" : "speaker.wave.2") { muted.toggle(); model.player.isMuted = muted }
                        .keyTag("⌥⌘U", .foot).help(muted ? "Sound on (⌥⌘U)" : "Sound off, in this preview only (⌥⌘U)")
                    icon("Full screen", "arrow.up.left.and.arrow.down.right") { fullScreen = true }.keyTag("⌥⌘F", .foot).help("Full screen (⌥⌘F)")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .quietButton().padding(.horizontal, 12)
    }

    // The time and the slider follow the playhead. As views of their own they don't have the whole page drawn again each time.
    private struct Clock: View {
        let model: EditorModel
        var body: some View {
            Text("\(clock(model.time)) / \(clock(model.length))")
                .accessibilityLabel("Playback time").accessibilityValue("\(Spoken.time(model.time)) of \(Spoken.time(model.length))")
        }
    }

    private struct Scrubber: View {
        let model: EditorModel
        var body: some View {
            Slider(value: Binding(get: { min(model.time, max(0.1, model.length)) }, set: { model.seek($0) }), in: 0...max(0.1, model.length)) { Text("Position") } onEditingChanged: { held in
                if held { model.pause() }
                model.scrubbing = held
            }
            .controlSize(.small).tint(Color.brass).accessibilityValue("\(Spoken.time(model.time)) of \(Spoken.time(model.length))")
        }
    }

    private var desktopHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Button { leave() } label: {
                    Image(systemName: "chevron.left").frame(width: 32, height: 36).contentShape(.rect)
                }
                .keyTag("⌘[", .foot).accessibilityLabel("Back").help("Back (⌘[)")
                Wordmark(size: 20)
                Rectangle().fill(Color.hairline).frame(width: 1, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.project.title).font(.display(.headline)).lineLimit(1).truncationMode(.middle)
                    if model.library.unsaved.contains(model.project.id) {
                        Label("Unsaved edits", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.brass)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                icon("Undo", "arrow.uturn.backward") { model.undo() }.keyTag("⌘Z", .foot).disabled(!model.canUndo).help("Undo (⌘Z)")
                icon("Redo", "arrow.uturn.forward") { model.redo() }.keyTag("⇧⌘Z", .foot).disabled(!model.canRedo).help("Redo (⇧⌘Z)")
            }
            HStack(spacing: 12) {
                Menu {
                    Picker("Shape", selection: Binding(get: { model.project.finish.shape }, set: { shape in model.update { $0.finish.shape = shape } })) {
                        ForEach(Finish.Shape.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "aspectratio").foregroundStyle(Color.muted)
                        Text(model.project.finish.shape == .original ? "Shape" : model.project.finish.shape.rawValue)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                    }
                    .font(.subheadline.weight(.medium)).fixedSize().padding(.horizontal, 12).frame(height: 36).gloss(false, in: .rect(cornerRadius: 9)).contentShape(.rect)
                }
                .flatMenu(nil).keyTag("⌥⌘R", .corner).help("Shape of the video (⌥⌘R)").accessibilityLabel("Shape, \(model.project.finish.shape.rawValue)")
                Picker("Version", selection: $model.showsCut) {
                    Text("Original").tag(false)
                    Text("Cut").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 150).keyTag("⌥⌘O", .corner)
                Button { finish() } label: {
                    Label(finishTitle, systemImage: finishTitle == "Review" ? "checklist" : "square.and.arrow.up")
                        .font(.headline).fixedSize().foregroundStyle(!model.holdsExport ? Color.onWalnut : Color.muted).padding(.horizontal, 18)
                        .frame(height: 40).gloss(!model.holdsExport, in: .rect(cornerRadius: 9)).contentShape(.rect)
                }.keyTag("⌘E", .corner).disabled(model.holdsExport)
                .help(model.holdsExport ? "Say the cuts look right first" : model.needsReview ? "Look at the cuts, then export (⌘E)" : "Export the edited video (⌘E)")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .quietButton()
    }

    /// Captions, layouts and the brand by name, and every other tool a click away.
    private func inspector(wide: Bool) -> some View {
        let open = tool ?? (wide && !listing && !folded ? .captions : nil)
        let other = open.map { !Tool.tabs.contains($0) } ?? true
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Tool.tabs) { item in tab(item.title, on: open == item) { openTool(item) }.keyTag(item.keys, .foot) }
                tab("Tools", on: other) { away { listing = true; folded = false; tool = nil } }
                if wide { icon("Hide the tools", "sidebar.right") { fold(true) }.keyTag("⌥⌘I", .foot).help("Shrink the tools to icons (⌥⌘I)") }
            }
            .padding(.leading, 8).padding(.trailing, wide ? 2 : 8).quietButton().zIndex(1)
            Divider()
            if let open {
                page(open).environment(\.closePanel) { away { tool = nil } }.environment(\.docked, wide && !other && !folded).id(open)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        toolRow(Tool.ask.title, Tool.ask.icon) { openTool(.ask) }.keyTag("⌘J")
                        ForEach(Tool.rail.filter { !Tool.tabs.contains($0) }) { item in toolRow(item.title, item.icon) { openTool(item) }.keyTag(item.keys) }
                        toolRow("Cover", "photo.badge.plus") { model.pause(); showsCover = true }.keyTag("⌥⌘0")
                        if canCompare { toolRow("Compare cuts", "rectangle.split.3x1") { model.pause(); comparing = true }.keyTag("⌥⌘C") }
                    }
                    .padding(14)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top).clipShape(.rect(cornerRadius: 14)).card(14)
    }

    private func tab(_ title: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.subheadline.weight(on ? .semibold : .medium)).foregroundStyle(on ? Color.brass : Color.muted).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 46)
                .overlay(alignment: .bottom) { if on { Rectangle().fill(Color.brass).frame(height: 2) } }.contentShape(.rect)
        }
        .quietButton().accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toolRow(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Color.brass).frame(width: 24).accessibilityHidden(true)
                Text(title).font(.callout.weight(.medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Color.stage.opacity(0.55), in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline, lineWidth: 0.75).allowsHitTesting(false) }.contentShape(.rect)
        }
        .quietButton()
    }

    /// The tools as icons, where the window has no room for their names.
    private func slimTools(wide: Bool) -> some View {
        ScrollView {
            VStack(spacing: 2) {
                if wide { icon("Show the tools", "sidebar.right") { fold(false) }.keyTag("⌥⌘I", .foot).help("Show the tools (⌥⌘I)"); Divider().padding(.horizontal, 12).padding(.vertical, 4) }
                icon(Tool.ask.title, Tool.ask.icon) { openTool(.ask) }.keyTag("⌘J", .foot).help("Ask LineCut (⌘J)")
                ForEach(Tool.rail) { item in icon(item.title, item.icon) { openTool(item) }.keyTag(item.keys, .foot).help(item.title) }
                icon("Cover", "photo.badge.plus") { model.pause(); showsCover = true }.keyTag("⌥⌘0", .foot).help("Cover")
                if canCompare { icon("Compare cuts", "rectangle.split.3x1") { model.pause(); comparing = true }.keyTag("⌥⌘C", .foot).help("Compare cuts") }
            }
            .quietButton().padding(.vertical, 8)
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).frame(width: 56).card(14)
    }

    private func openTool(_ item: Tool) {
        if item == .ask { asked += 1 }
        if tool == item { return }
        away { show(item) }
    }
    private func show(_ item: Tool) {
        model.pause()
        if tool != nil && tool != item { leaveTool() }
        listing = !Tool.tabs.contains(item)
        tool = item
    }

    /// Where the window is narrow the names give way to icons, those of Start and End last.
    private var desktopTools: some View {
        ViewThatFits(in: .horizontal) { filmRow(names: 5); filmRow(names: 3); filmRow(names: 2); filmRow(names: 0) }
    }

    private func filmRow(names: Int) -> some View {
        HStack(spacing: names == 5 ? 6 : 2) {
            filmTool("Start here", Self.startIcon, "Start the video here (⌥⌘[)", named: names > 1) { model.trim(.start) }.keyTag("⌥⌘[", .corner).disabled(!model.able.start).accessibilityLabel("Start the video here")
            filmTool("Split", "square.split.2x1", "Split at the playhead (⌘B)", named: names > 2) { model.split() }.keyTag("⌘B", .corner).disabled(!model.able.split)
            filmTool("End here", Self.endIcon, "End the video here (⌥⌘])", named: names > 1) { model.trim(.end) }.keyTag("⌥⌘]", .corner).disabled(!model.able.end).accessibilityLabel("End the video here")
            filmTool(model.placed.map { "Remove \($0)" } ?? "Remove", "trash", "Remove this \(model.placed ?? "part") (⌘⌫)", named: names > 3) { model.remove() }.keyTag("⌘⌫", .corner).disabled(!model.canRemove)
            if model.project.deferredSpeech != true && model.project.template == nil {
                tightness { filmLabel("Pauses", "arrow.right.and.line.vertical.and.arrow.left", named: names > 4) }.keyTag("⌥⌘P", .corner).help("How much of each pause stays (⌥⌘P)")
            }
            Spacer(minLength: 0)
            Button { fitFilm += 1 } label: { Text("Fit").fixedSize().padding(.horizontal, 8).frame(height: 32).contentShape(.rect) }.keyTag("⌘0", .corner).help("Show the whole video (⌘0)")
            Image(systemName: "minus.magnifyingglass").foregroundStyle(Color.muted).keyTag("⌘−", .above).accessibilityHidden(true)
            // Even steps along the slider feel even to the eye.
            Slider(value: Binding(get: { log(timelineScale) }, set: { timelineScale = exp($0) }), in: log(8)...log(240))
                .controlSize(.small).tint(Color.brass).frame(minWidth: 40, idealWidth: 40, maxWidth: 130).accessibilityLabel("Timeline zoom")
            Image(systemName: "plus.magnifyingglass").foregroundStyle(Color.muted).keyTag("⌘=", .above).accessibilityHidden(true)
        }
        .font(.subheadline.weight(.medium)).lineLimit(1).quietButton()
    }

    /// The half that stays is the filled one.
    static let startIcon = "square.righthalf.filled", endIcon = "square.lefthalf.filled"

    private func filmTool(_ title: String, _ symbol: String, _ help: String, named: Bool = true, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { filmLabel(title, symbol, named: named) }.help(help)
    }

    private func filmLabel(_ title: String, _ symbol: String, named: Bool = true) -> some View {
        Label { if named { Text(title) } } icon: { Image(systemName: symbol) }.fixedSize().padding(.horizontal, 7).frame(height: 32).contentShape(.rect).accessibilityLabel(title)
    }

    enum Tool: String, CaseIterable, Identifiable {
        /// What opens it on a Mac.
        var keys: String? {
            switch self { case .layouts: "⌥⌘Y"; case .brand: "⌥⌘B"; case .ask: "⌘J"; default: Tool.rail.firstIndex(of: self).map { "⌥⌘\($0 + 2)" } }
        }
        case ask, studio, captions, text, sound, look, scenes, length, brief, layouts, brand
        /// Always in sight beside the picture on a Mac.
        static let tabs = [Tool.captions, .layouts, .brand]
        /// Down the side of the Mac editor, and in its Tools menu.
        static let rail = [Tool.captions, .text, .sound, .look, .scenes, .length, .brief, .studio]
        /// In the iPhone's list, where the shape has no menu of its own on the page.
        static let list = [Tool.captions, .text, .sound, .layouts, .look, .scenes, .length, .brief, .studio]
        var id: Self { self }
        var title: String {
            switch self {
            case .ask: "Ask LineCut"; case .studio: "Creator studio"; case .length: "Length"; case .brief: "Must-say lines"
            case .look: "Speed, zoom, color"; case .layouts: onMac ? "Layouts" : "Shape"
            default: rawValue.capitalized
            }
        }
        var icon: String {
            switch self {
            case .ask: "sparkles"; case .studio: "wand.and.stars"; case .layouts: "aspectratio"; case .brand: "paintpalette"
            case .scenes: "rectangle.stack"; case .brief: "checklist"; case .length: "timer"; case .captions: "captions.bubble"
            case .text: "textformat"; case .sound: "music.note"; case .look: "slider.horizontal.3"
            }
        }
    }

    // MARK: iPhone

    /// The picture on top, the words or the film under it, and play at the thumb.
    private var hand: some View {
        VStack(spacing: 0) {
            // Under the film are its buttons, so what a cut saved shows on the picture there.
            player.sealed().overlay(alignment: .bottom) { if byHand { CutSignal(model: model) } }
            VStack(spacing: 0) {
                handHeading
                VStack(spacing: 0) {
                    if byHand {
                        timeline
                        filmTools
                        handHint
                    } else {
                        if !model.isPreviewing && model.reviewAt == nil { askBar.padding(.horizontal, 16).padding(.bottom, 6) }
                        transcript.sealed()
                    }
                }
                .overlay(alignment: .bottom) { if !byHand { CutSignal(model: model) } }
                passBar.padding(.horizontal, 16).padding(.vertical, 8)
            }
            .background { UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18).fill(Color.surface).stroke(Color.hairline, lineWidth: 0.75).ignoresSafeArea(edges: .bottom) }
        }
    }

    private var handHeading: some View {
        HStack(spacing: 0) {
            Picker("Edit by", selection: $byHand) { Text("Words").tag(false); Text("Timeline").tag(true) }
                .pickerStyle(.segmented).labelsHidden().frame(minWidth: 136, maxWidth: 176)
            Spacer(minLength: 4)
            icon("Undo", "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo)
            icon("Redo", "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo)
            // The list would open behind a tool that is still there.
            Button { model.pause(); tool = nil; slide(true) } label: {
                Label("Tools", systemImage: "slider.horizontal.3").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass).fixedSize()
                    .padding(.horizontal, 12).frame(height: 36).background(Color.chosen, in: .rect(cornerRadius: 10)).ownFace().frame(minHeight: 48).contentShape(.rect)
            }
            .padding(.leading, 6)
        }
        .quietButton().foregroundStyle(Color.ink).padding(.leading, 14).padding(.trailing, 14).padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func slide(_ open: Bool) { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { showsMore = open } }

    /// Every name in full and all in one size, the largest that fits side by side.
    private var filmTools: some View {
        ViewThatFits(in: .horizontal) {
            filmTiles(.xxLarge)
            filmTiles(.xLarge)
            filmTiles(.large)
            filmTiles(.large, whole: false)
        }
        .foregroundStyle(Color.ink).padding(.horizontal, 12).padding(.top, 8)
    }

    private func filmTiles(_ size: DynamicTypeSize, whole: Bool = true) -> some View {
        HStack(spacing: 0) {
            tile("Start here", Self.startIcon, whole) { model.trim(.start); knowsFilm = true }.disabled(!model.able.start).accessibilityLabel("Start the video here")
            tile("Split", "square.split.2x1", whole) { model.split(); knowsFilm = true }.disabled(!model.able.split)
            tile("End here", Self.endIcon, whole) { model.trim(.end); knowsFilm = true }.disabled(!model.able.end).accessibilityLabel("End the video here")
            tile("Remove", "trash", whole) { model.remove() }.disabled(!model.canRemove)
            tile("Text", Tool.text.icon, whole) { openTool(.text) }
            tile("Sound", Tool.sound.icon, whole) { openTool(.sound) }
        }
        .dynamicTypeSize(...size)
    }

    private func tile(_ title: String, _ symbol: String, _ whole: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { ToolTile(title: title, symbol: symbol, whole: whole).frame(maxWidth: .infinity) }.quietButton()
    }

    private var playBar: some View {
        HStack(spacing: 14) {
            Button { model.toggle() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.title3).foregroundStyle(Color.brass)
                    .contentTransition(.symbolEffect(.replace)).frame(width: 52, height: 52).gloss(false, in: .rect(cornerRadius: 14)).contentShape(.rect)
            }
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            VStack(alignment: .leading, spacing: 2) {
                Scrubber(model: model)
                Clock(model: model).font(.footnote.monospacedDigit()).foregroundStyle(Color.muted)
            }
            icon("Forward 10 seconds", "goforward.10") { model.seek(model.time + 10) }.font(.title3)
            Button { model.pause(); start = .speed; tool = .look } label: {
                Text("\(model.project.finish.speed.formatted(.number.precision(.fractionLength(0...2))))×").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Color.brass)
                    .frame(minWidth: 48).frame(height: 48).gloss(false, in: .rect(cornerRadius: 14)).contentShape(.rect)
            }
            .accessibilityLabel("Speed, \(model.project.finish.speed.formatted()) times")
        }
        .quietButton().foregroundStyle(Color.ink)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background { Color.surface.ignoresSafeArea() }
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 0.75) }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Every tool in a panel that slides in over the page.
    private var toolPanel: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { slide(false) }.accessibilityHidden(true)
            // Scrolls only where it is taller than the page, as below a message at the top of a small iPhone.
            ViewThatFits(in: .vertical) {
                toolNames
                ScrollView { toolNames }
            }
            .quietButton().foregroundStyle(Color.ink)
            .frame(width: textSize > .large ? 252 : 226) // the longest name in full
            .background { UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18).fill(Color.surface).stroke(Color.hairline, lineWidth: 0.75).shadow(color: .black.opacity(0.16), radius: 16, x: -4) }
            .padding(.bottom, 12)
            .accessibilityAddTraits(.isModal).accessibilityAction(.escape) { slide(false) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
    }

    private var toolNames: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                panelTitle("TOOLS")
                Spacer(minLength: 0)
                Button { slide(false) } label: { Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("Close")
            }
            panelRow(Tool.ask.title, Tool.ask.icon) { openTool(.ask) }
            ForEach(Tool.list) { item in panelRow(item.title, item.icon) { openTool(item) } }
            panelRow("Cover", "photo.badge.plus") { showsCover = true }
        }
        .padding(.vertical, 8)
    }

    private func panelTitle(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).kerning(1.4).foregroundStyle(Color.brass).padding(.leading, 18).accessibilityAddTraits(.isHeader)
    }

    private func panelRow(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button { slide(false); act() } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).frame(width: 24).accessibilityHidden(true)
                Text(title).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).frame(minHeight: 46).contentShape(.rect)
        }
    }

    /// The largest text needs the room while the cuts are being looked at.
    private var tiny: Bool { tool == nil && (small || model.reviewAt != nil && textSize.isAccessibilitySize) }

    /// Whether the big play sign is on the picture. It would cover what a tool has just changed there.
    private var sign: Bool { !model.isPlaying && model.placing == nil && model.problem == nil && model.length > 0 && !(tool != nil && model.bare) }

    private var player: some View {
        // The picture grows back while a tool is open, since the tool changes it.
        Group {
            if byHand { Color.clear.frame(maxHeight: .infinity) }
            else { Color.clear.containerRelativeFrame(.vertical) { height, _ in height * (tiny ? 0.15 : 0.32) } }
        }.overlay {
            screen
                .overlay {
                    if sign {
                        Image(systemName: "play.fill").font(tiny && !byHand ? .footnote : .title2).dynamicTypeSize(...DynamicTypeSize.xLarge).foregroundStyle(.white)
                            .frame(width: tiny && !byHand ? 36 : 60, height: tiny && !byHand ? 36 : 60).background(.black.opacity(0.5), in: .circle)
                            .overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1) }.allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
        .overlay(alignment: .topLeading) {
            if model.placing == nil && model.project.template == nil {
                Button { model.showsCut.toggle() } label: { badge { Label(model.showsCut ? "Cut" : "Original", systemImage: "arrow.left.arrow.right") } }
                    .accessibilityLabel(model.showsCut ? "Showing the cut" : "Showing the original").accessibilityHint("Switches between them")
            }
        }
        .overlay(alignment: .topTrailing) {
            if model.placing == nil {
                Button { muted.toggle(); model.player.isMuted = muted } label: { badge { Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill") } }
                    .accessibilityLabel(muted ? "Sound on" : "Sound off")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !byHand && model.placing == nil {
                Button { resize() } label: { badge { Image(systemName: small ? "rectangle.expand.vertical" : "rectangle.compress.vertical") } }
                    .accessibilityLabel(small ? "Larger picture" : "Smaller picture")
            }
        }
        .quietButton().padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 10)
    }

    private func badge(_ label: () -> some View) -> some View {
        label().font(.footnote.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 11).frame(height: 32)
            .background(.black.opacity(0.6), in: .capsule).ownFace().padding(8).contentShape(.rect).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var screen: some View {
        ZStack {
            PlayerLayer(player: model.player)
            if model.length == 0, model.problem == nil { ProgressView().tint(.white).accessibilityLabel("Opening the preview") }
            if let problem = model.problem {
                Text(problem).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center).padding(24)
            }
        }
        .overlay { placer }
        .aspectRatio(model.frame.width / model.frame.height, contentMode: .fit)
        .framed(14)
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { pictureSize = $0 }
        .onTapGesture { place in
            // Words, a sticker or a photo on the picture open for changes. While it plays, a tap anywhere stops it, and the play sign on an iPhone always plays.
            let onSign = !onMac && sign && hypot(place.x - pictureSize.width / 2, place.y - pictureSize.height / 2) < (tiny && !byHand ? 20 : 32)
            if !model.isPlaying, !onSign, pictureSize.width > 0, let there = model.overlay(at: CGPoint(x: place.x / pictureSize.width, y: place.y / pictureSize.height)) { open(there) }
            else { model.toggle() }
        }
        .accessibilityElement()
        .accessibilityLabel("Video preview")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.toggle() }
    }

    /// New text at the playhead, open in the text panel and ready for typing.
    private func addText() {
        away {
            if onMac { show(.text) } else { tool = .text }
            model.addText()
        }
    }

    /// The text panel, with this one open in it.
    private func open(_ overlay: Overlay) {
        model.pause()
        if onMac { openTool(.text) } else { tool = .text }
        model.open(overlay)
    }

    /// A handle beside the text or sticker being placed, so it doesn't cover the words. Dragging anywhere on the picture moves it.
    @ViewBuilder private var placer: some View {
        if let id = model.placing, let overlay = model.project.overlays.first(where: { $0.id == id }) {
            GeometryReader { box in
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.footnote.weight(.bold)).foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .padding(7).background(.black.opacity(0.85), in: .circle)
                    .position(handlePlace(for: overlay, in: box.size))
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

    /// Above it or below, else to its right or left: inside the picture, and where it covers the least of the other words.
    private func handlePlace(for overlay: Overlay, in size: CGSize) -> CGPoint {
        let (project, plan, now, own) = (model.project, model.plan, model.time, CaptionPainter.room(of: overlay, in: size))
        let others = project.overlays.filter { other in other.id != overlay.id && project.shown(other, in: plan).map { plan.shows($0, at: now) } ?? false }
            .map { CaptionPainter.room(of: $0, in: size) }
        func covered(_ spot: CGPoint) -> Double {
            let handle = CGRect(x: spot.x - 16, y: spot.y - 16, width: 32, height: 32)
            return others.map { $0.intersection(handle) }.reduce(0) { $1.isNull ? $0 : $0 + $1.width * $1.height }
        }
        let spots = [CGPoint(x: own.midX, y: own.minY - 14), CGPoint(x: own.midX, y: own.maxY + 14), CGPoint(x: own.maxX + 14, y: own.midY), CGPoint(x: own.minX - 14, y: own.midY)]
            .filter(CGRect(origin: .zero, size: size).insetBy(dx: 14, dy: 14).contains)
        return spots.min { covered($0) < covered($1) } ?? CGPoint(x: own.midX, y: min(own.maxY + 14, size.height - 14))
    }

    private var hasVisibleLanes: Bool {
        model.showsCut && (!model.project.overlays.isEmpty || !model.project.sounds.isEmpty)
    }

    private var timeline: some View {
        Timeline(model: model, scale: $timelineScale, openOverlay: { id in
            if let overlay = model.project.overlays.first(where: { $0.id == id }) { open(overlay) }
        }, openSound: {
            model.showsCut = true
            if onMac { openTool(.sound) } else { tool = .sound }
        }, tall: onMac || hasVisibleLanes && byHand, roomy: byHand, addText: addText, macFilm: macFilm, fit: fitFilm)
    }

    @ViewBuilder private var handHint: some View {
        if model.project.template != nil || !knowsFilm { Text(model.project.template != nil ? "Tap Text to edit words, or Tools to move pictures." : "Slide the film, then tap Start here, Split or End here.")
            .font(.footnote).fixedSize(horizontal: false, vertical: true).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 6)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
    }

    private struct ToolTile: View {
        let title: String
        let symbol: String
        let whole: Bool
        @Environment(\.isEnabled) private var on
        var body: some View {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3.weight(.medium)).frame(height: 24)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: whole, vertical: false)
            }
            .opacity(on ? 1 : 0.4)
            .padding(.horizontal, 2).frame(minWidth: 48, minHeight: 58).contentShape(.rect)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
        }
    }

    private var tightnessPicker: some View {
        Picker("Tightness", selection: Binding(get: { model.edits.tightness }, set: { level in model.change { $0.tightness = level } })) {
            Text("Loose, keeps more air").tag(Tightness.loose)
            Text("Standard").tag(Tightness.standard)
            Text("Tight, shortest pauses").tag(Tightness.tight)
        }
    }

    private func tightness(_ radius: Double? = 10, @ViewBuilder _ label: () -> some View) -> some View {
        Menu { tightnessPicker } label: { label() }
        .flatMenu(radius)
        .accessibilityLabel("Pauses, \(model.edits.tightness.rawValue)")
    }

    private func icon(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(.rect)
        }.accessibilityLabel(name)
    }

    private var transcript: some View {
        let kept = model.kept, lines = found
        return ScrollViewReader { scroll in
            ScrollView {
                if model.project.deferredSpeech == true { ReadWords(model: model).padding(16) } else { LazyVStack(alignment: .leading, spacing: 10) {
                    if !model.isPreviewing { summary }
                    if let note { notice(note) }
                    if !model.isPreviewing, finding.isEmpty, model.library.startedUsual == model.project.id, Usual.saved?.isUsed(by: model.project) == true { usualNote }
                    if !knowsWords, !model.isPreviewing {
                        if onMac {
                            Label("Click a word to cut it or put it back. Right-click it for its sentence and more.", systemImage: "hand.tap").font(.footnote).foregroundStyle(Color.muted)
                        } else {
                            VStack(spacing: 2) {
                                HStack(spacing: 12) {
                                    Rectangle().fill(Color.brass.opacity(0.6)).frame(height: 0.75)
                                    Text("Tap any word to cut").font(.display(.body, .regular)).foregroundStyle(Color.ink).layoutPriority(1)
                                    Rectangle().fill(Color.brass.opacity(0.6)).frame(height: 0.75)
                                }
                                Text("Tap again to put it back. Hold for the whole sentence.").font(.footnote).foregroundStyle(Color.muted)
                            }
                            .multilineTextAlignment(.center).accessibilityElement(children: .combine)
                        }
                    }
                    if lines.isEmpty && !finding.isEmpty { nobodySays }
                    ForEach(lines) { line in lineRow(line, kept: kept) }
                }
                .padding(16) }
            }
            .onChange(of: model.currentLine) { _, line in
                guard model.isPlaying || model.scrubbing, let line else { return }
                withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(line, anchor: .center) }
            }
            .onChange(of: model.reviewItem?.id) { _, _ in
                guard let item = model.reviewItem, let line = model.lines.first(where: { $0.words.contains { $0.id == item.id } }) else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo(line.id, anchor: .center) }
            }
            .onChange(of: model.isPreviewing) { _, on in
                guard on, let cuts = model.pass?.cuts, let line = model.lines.first(where: { $0.words.contains { cuts.contains($0.id) } }) else { return }
                finding = ""
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo(line.id, anchor: .center) }
            }
        }
    }

    /// Offers words that were said and look alike.
    private var nobodySays: some View {
        let near = Nearest.words(to: finding, in: model.project.take.words.filter { $0.kind == .word }.map { model.edits.text($0) })
        return VStack(alignment: .leading, spacing: 10) {
            Text("Nobody says “\(finding)” in this video.").foregroundStyle(Color.ink)
            if !near.isEmpty {
                Text("These are close:").font(.footnote).foregroundStyle(Color.muted)
                FlowLayout(gap: 8) { ForEach(near, id: \.self) { word in pick(word) { finding = word } } }
            }
            pick("Show all the words") { finding = "" }
        }
        .padding(.vertical, 12)
    }

    private var usualNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Started with your usual captions and pause length.").font(.footnote).foregroundStyle(Color.ink)
            HStack(spacing: 8) {
                pick("Keep them") { withAnimation(reduceMotion ? nil : .default) { model.library.startedUsual = nil } }
                pick("Start plain") { withAnimation(reduceMotion ? nil : .default) { model.update { UsualStyle.clear(&$0) }; model.library.startedUsual = nil } }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.brassSoft, in: .rect(cornerRadius: 12))
    }

    private func pick(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.brass).fewLines(1).padding(.horizontal, 12).frame(minHeight: onMac ? 30 : 44)
                .background(Color.surface, in: .rect(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }.contentShape(.rect)
        }
        .quietButton()
    }

    /// What is said, line by line, or only the lines with the word being looked for.
    private var found: [EditorModel.Line] {
        guard !finding.isEmpty else { return model.lines }
        return model.lines.filter { line in
            line.words.filter { $0.kind == .word }.map { model.edits.text($0) }.joined(separator: " ").localizedCaseInsensitiveContains(finding)
        }
    }

    /// The moment it starts, then its words.
    private func lineRow(_ line: EditorModel.Line, kept: Set<Int>) -> some View {
        // A sliver left where a cut fell inside a word is too short to work with.
        let words = line.words.filter { $0.kind != .sound || $0.length >= 0.1 }
        let stays = words.contains { kept.contains($0.id) }
        let start = words.first?.start ?? 0
        // The time on screen, so VoiceOver says the same one.
        let shown = clock(model.showsCut ? model.plan.output(at: start) : start)
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                Button { if let first = words.first { model.play(from: first) } } label: {
                    Text(shown).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Color.muted)
                        .frame(minWidth: onMac ? 34 : 44, minHeight: onMac ? 24 : 32, alignment: .leading).padding(.horizontal, onMac ? 6 : 0).contentShape(.rect)
                }
                .quietButton(6).padding(.leading, onMac ? -6 : 0).accessibilityLabel("Line \(line.number), play from \(shown)").accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !model.isPreviewing, words.contains(where: { !model.edits.locked.contains($0.id) }) {
                    Button { withAnimation(reduceMotion ? nil : .default) { model.cutLine(line, stays) } } label: {
                        Image(systemName: stays ? "scissors" : "arrow.uturn.backward").font(.footnote.weight(.semibold)).foregroundStyle(Color.brass)
                            .frame(width: onMac ? 32 : 44, height: onMac ? 26 : 44).contentShape(.rect)
                    }
                    .quietButton().keyTag(line.id == model.currentLine && showsWords ? "⌘D" : nil, .before).help(stays ? "Cut this line (⌘D when it is playing)" : "Put this line back")
                    .accessibilityLabel(stays ? "Cut the line at \(shown)" : "Put back the line at \(shown)")
                }
                }
                FlowLayout(gap: 0) { ForEach(words) { chip($0, kept: kept.contains($0.id), here: line.id == model.currentLine) } }
            }
        }
        .padding(.vertical, onMac ? 2 : 6)
        .id(line.id)
    }

    /// What the cut did, in two short lines so the words start high on the screen.
    private var summary: some View {
        let removed = model.removed
        // Beside its buttons the largest text has no room for whole words.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(cutLine(model.project, long: model.cutLength)).font(.display(.headline)).foregroundStyle(Color.ink)
                    .contentTransition(.numericText())
                if !removed.isEmpty {
                    Text("Removed " + removed.map(\.text).joined(separator: ", ")).font(.footnote).foregroundStyle(Color.muted)
                }
            }
            Spacer(minLength: 0)
            if model.pass == nil { tightness(nil) { Image(systemName: "arrow.right.and.line.vertical.and.arrow.left").font(.subheadline.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(Color.ink).frame(width: 44, height: 44).background(Color.brassSoft, in: .circle).ownFace() }.help("How short the pauses get") }
            if !removed.isEmpty {
                Menu {
                    ForEach(removed, id: \.reason) { item in
                        Button(item.text) { model.update { $0.putBack(item.reason) } }
                    }
                } label: {
                    Text("Put back").font(.subheadline.weight(.medium)).foregroundStyle(Color.brass).fixedSize()
                        .padding(.horizontal, 14).frame(minHeight: 44).background(Color.brassSoft, in: .capsule).ownFace().contentShape(.capsule)
                }
                .flatMenu(nil).fixedSize()
            }
        }
    }

    private var note: String? {
        if model.project.template != nil { return "Made from a template. \(onMac ? "Open Text under Tools" : "Tap Text") to change the words." }
        if model.project.take.isQuiet { return "No talking in this video. Use Timeline to cut it by hand." }
        if !model.project.hasTranscript { return "Pauses only. LineCut couldn't read the words in this video." }
        if let spans = model.project.take.unread, let first = spans.first {
            return "LineCut couldn't read the words from \(clock(first.start)) to \(clock(first.end)) of your recording\(spans.count > 1 ? ", and \(spans.count - 1) more like it" : ""). There are no captions or cuts there yet."
        }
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
                Button { model.startReading() } label: {
                    Text(model.isReading ? "Reading…" : "Try reading again").fontWeight(.medium).foregroundStyle(Color.brass).frame(minHeight: 44).contentShape(.rect)
                }
                .disabled(model.isReading)
            } else if model.project.take.unread != nil {
                Button { model.readMissing() } label: {
                    Text(model.isReading ? model.readingStep : "Read that part again").fontWeight(.medium).foregroundStyle(Color.brass).frame(minHeight: 44).contentShape(.rect)
                }
                .disabled(model.isReading).accessibilityHint("Your cuts and corrections stay as they are")
            }
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brassSoft, in: .rect(cornerRadius: 12))
    }

    private func chip(_ word: Word, kept: Bool, here: Bool = false) -> some View {
        let marked = model.isPreviewing && model.pass?.cuts.contains(word.id) == true
        return WordChip(word: word, text: model.edits.text(word).isEmpty ? word.text : model.edits.text(word), kept: kept && !marked, marked: marked, locked: model.edits.locked.contains(word.id),
                 playing: model.current == word.id, stopped: !model.isPlaying, fresh: model.cutNote?.words.contains(word.id) == true, asked: model.reviewItem?.ids.contains(word.id) == true, here: here, found: !finding.isEmpty && finding.split(separator: " ").contains { word.text.localizedCaseInsensitiveContains($0) }) {
            if model.isPreviewing { model.leave(word); return }
            model.change(by: .person) { $0.toggle(word, kept: kept) }
            knowsWords = true
        }
        .contextMenu {
            WordMenu(model: model, word: word, kept: kept, flip: { flipSentence(of: word); knowsWords = true }) { fixedText = model.edits.text(word); fixing = word }
        }
    }
}

/// What a word offers when it is held or right-clicked. A view of its own, so nothing is looked up before it opens.
private struct WordMenu: View {
    let model: EditorModel
    let word: Word
    let kept: Bool
    let flip: () -> Void
    let fix: () -> Void

    var body: some View {
        Button("Play from here", systemImage: "play") { model.play(from: word) }
        if word.kind == .word {
            let plays = model.playsSentence(of: word)
            Button(plays ? "Cut this sentence" : "Put this sentence back", systemImage: plays ? "scissors" : "arrow.uturn.backward", action: flip)
        }
        if kept {
            if model.canTrim(.start, with: word) { Button("Start the video here", systemImage: EditorView.startIcon) { model.trim(.start, with: word) } }
            if model.canTrim(.end, with: word) { Button("End the video here", systemImage: EditorView.endIcon) { model.trim(.end, with: word) } }
        }
        Divider()
        if !model.lines.contains(where: { $0.id == word.id }) {
            Button("Start a new scene here", systemImage: "square.split.2x1") { model.update { $0.split(at: word.id) } }
        }
        if word.kind == .word { Button("Fix word", systemImage: "pencil", action: fix) }
        if model.edits.locked.contains(word.id) {
            Button("Unlock", systemImage: "lock.open") { model.change(by: .person) { $0.locked.remove(word.id) } }
        } else {
            Button(word.kind == .word ? "Lock, never cut" : "Lock this shot", systemImage: "lock") { model.change { $0.locked.insert(word.id) } }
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

/// Says what the last cut saved, offers it back, and leaves by itself.
struct CutSignal: View {
    let model: EditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func row(_ said: String, _ saved: String, sentence word: Word? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(Color.brass).accessibilityHidden(true)
            Text(said).font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(Color.ink).accessibilityLabel("\(saved) seconds shorter")
            if let word {
                offer(onMac ? "Whole sentence" : "Sentence", "scissors") { model.flipSentence(of: word) }.accessibilityLabel("Cut the whole sentence").help("Cut the whole sentence")
            }
            offer("Undo", "arrow.uturn.backward") { model.undo() }
        }
        .lineLimit(1).fixedSize().padding(.horizontal, 16)
    }

    private func offer(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.hairline).frame(width: 0.75, height: 18)
            Button { withAnimation(reduceMotion ? nil : .default) { act() } } label: {
                Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass)
                    .frame(minHeight: onMac ? 34 : 44).contentShape(.rect)
            }
            .quietButton()
        }
    }

    var body: some View {
        ZStack {
            if let note = model.cutNote {
                let saved = max(0.1, note.saved).formatted(.number.precision(.fractionLength(1)))
                // The wider choice first, and with large text on a small iPhone just the time.
                ViewThatFits(in: .horizontal) {
                    if let word = model.cutFromSentence {
                        row("\(saved)s shorter", saved, sentence: word)
                        row("−\(saved)s", saved, sentence: word)
                    }
                    row("\(saved)s shorter", saved)
                }
                .background { RoundedRectangle(cornerRadius: 12).fill(Color.surface).stroke(Color.brass.opacity(0.35), lineWidth: 1).shadow(color: .black.opacity(0.12), radius: 10, y: 3) }
                .padding(.bottom, 12)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                .task(id: note.id) {
                    try? await Task.sleep(for: .seconds(model.cutFromSentence == nil ? 4 : 7))
                    guard !Task.isCancelled, model.cutNote == note else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { model.cutNote = nil }
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.cutNote?.id)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(trigger: model.cutNote?.id) { _, now in now == nil ? nil : .impact(weight: .light) }
    }
}

/// The small field around a word or a pause.
private struct Chip: ViewModifier {
    let color: Color?
    @Environment(\.lit) private var lit
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: onMac ? 6 : 10)
        content.background { if let color { shape.fill(color).overlay { if lit { shape.fill(Color.brass.opacity(0.22)) } } } }.hasFace(color != nil)
    }
}

struct WordChip: View {
    let word: Word
    let text: String
    let kept: Bool
    /// The first pass would cut it.
    var marked = false
    let locked: Bool
    let playing: Bool
    var stopped = true
    /// Just cut, so it glows until the note about it goes.
    var fresh = false
    /// The cut being looked at in the review.
    var asked = false
    /// In the line under the playhead.
    var here = false
    var found = false
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 3) {
                if locked { Image(systemName: "lock.fill").font(.caption2) }
                Text(shown)
                    .font(word.kind == .word ? (onMac ? .body : .display(.title3, .regular)) : .footnote.monospacedDigit())
                    .strikethrough(!kept, color: .brass)
            }
            .foregroundStyle(playing ? Color.onIvory : kept || marked || fresh || asked ? Color.ink : Color.muted)
            .padding(.horizontal, onMac ? (word.kind == .word ? 3 : 7) : word.kind == .word ? 4 : 9)
            .padding(.vertical, onMac ? 3 : word.kind == .word ? 4 : 6)
            .modifier(Chip(color: playing ? .ivory : locked || found || marked || fresh || asked ? .brassSoft : word.kind == .word ? nil : .lift))
            .overlay { if asked { RoundedRectangle(cornerRadius: onMac ? 6 : 10).strokeBorder(Color.brass, lineWidth: 1.5).allowsHitTesting(false) } }
            .overlay(alignment: .bottom) { if !onMac && here && kept && !playing && word.kind == .word { Rectangle().fill(Color.brass.opacity(0.75)).frame(height: 1.5).allowsHitTesting(false) } }
            .frame(minWidth: onMac ? nil : 28, minHeight: onMac ? 32 : 44)
            .contentShape(.rect)
        }
        .quietButton(6)
        .accessibilityLabel(spoken)
        .accessibilityValue([marked ? "Marked to cut" : kept ? nil : "Cut", locked ? "Locked" : nil, playing && stopped ? "Playhead is here" : nil].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint(marked ? "Leaves it in" : locked ? "Hold to unlock" : kept ? "Cuts it from the video" : "Puts it back in the video")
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
        case .word: word.auto == .filler || word.auto == .retake ? text.trimmingCharacters(in: .punctuationCharacters) + (word.auto == .filler ? ", filler" : ", retake") : text
        case .pause: String(format: word.auto == .shot ? "Product shot, %.1f seconds" : "Pause, %.1f seconds", word.length)
        case .sound: String(format: "Sound without words, %.1f seconds", word.length)
        }
    }
}

struct FlowLayout: Layout {
    var gap = 1.0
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
            x += size.width + gap
            row = max(row, size.height)
        }
        return (spots, y + row)
    }
}

extension AVPlayer {
    /// iOS and macOS can write subtitles of their own on a video, for one while its sound is off. In an editor they look like part of the video, so only LineCut's captions show.
    func plain() -> Self { appliesMediaSelectionCriteriaAutomatically = false; return self }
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
    @State private var player = AVPlayer().plain()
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
                } label: { Text("Use this cut").font(.headline).foregroundStyle(ready ? Color.onWalnut : Color.muted).frame(maxWidth: .infinity, minHeight: 34) }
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
