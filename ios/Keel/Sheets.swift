import KeelCore
import SwiftUI

struct CaptionSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closePanel) private var closePanel
    @Environment(\.docked) private var docked

    var body: some View {
        NavigationStack {
            Form { Group {
                if model.project.deferredSpeech == true { Section { ReadWords(model: model) } }
                if model.project.look.style != .off {
                    Section { NavigationLink { CaptionList(model: model) } label: { Label("Read and correct captions", systemImage: "text.bubble") } }
                }
                Section {
                    choice("Style", \.style) { style in
                        switch style { case .off: "Off"; case .clean: "Clean"; case .block: "Block"; case .pop: "Pop" }
                    }
                } footer: { Text("Pop lights up each word as it is said.").foregroundStyle(Color.muted) }
                if model.project.look.style != .off {
                    Section {
                        Picker("Animation", selection: Binding(get: { model.project.look.motion }, set: { motion in
                            model.update { $0.look.motion = motion }
                        })) {
                            ForEach([Motion.none, .fade, .pop, .rise], id: \.self) { motion in
                                Text(motion.rawValue.capitalized).tag(motion)
                            }
                        }
                        choice("Position", \.place) { $0.rawValue.capitalized }
                        choice("Size", \.size) { $0.rawValue.capitalized }
                        Picker("Font", selection: Binding(get: { model.project.look.face }, set: { face in model.update { $0.look.face = face } })) { ForEach(Face.allCases) { Text($0.rawValue.capitalized).tag($0) } }
                        swatches
                        Stepper("Up to \(model.project.look.perLine) words at a time", value: Binding(
                            get: { model.project.look.perLine }, set: { count in model.update("line") { $0.look.perLine = count } }), in: 1...8)
                        Toggle("All capitals", isOn: Binding(get: { model.project.look.capitals }, set: { on in model.update { $0.look.capitals = on } }))
                    } footer: { Text("Captions stay clear of the buttons TikTok and Reels put on the right. To correct a word, \(onMac ? "right-click" : "hold") it in the transcript.").foregroundStyle(Color.muted) }
                }
            }.listRowBackground(Color.frost) }
            .glassForm()
            .toolPage(docked)
            .navigationTitle("Captions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if !docked { DoneItem { if let closePanel { closePanel() } else { dismiss() } } } }
        }
    }

    private var swatches: some View {
        HStack(spacing: 4) {
            Text("Highlight, for Pop")
            Spacer(minLength: 0)
            ForEach(CaptionLook.Accent.allCases) { accent in
                let on = model.project.look.accent == accent
                Button { model.update { $0.look.accent = accent } } label: {
                    Circle().fill(Color(red: accent.rgb.0, green: accent.rgb.1, blue: accent.rgb.2)).frame(width: 24, height: 24)
                        .overlay { Circle().strokeBorder(Color.hairline, lineWidth: 1) }
                        .padding(4).overlay { if on { Circle().strokeBorder(Color.brass, lineWidth: 2) } }
                        .frame(width: onMac ? 34 : 44, height: onMac ? 34 : 44).contentShape(.circle)
                }
                .quietButton(17).accessibilityLabel(accent.rawValue.capitalized).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func choice<Value: Hashable & CaseIterable & Identifiable>(_ title: String, _ path: WritableKeyPath<CaptionLook, Value>, name: @escaping (Value) -> String) -> some View where Value.AllCases: RandomAccessCollection {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline)
            Picker(title, selection: Binding(get: { model.project.look[keyPath: path] }, set: { value in model.update { $0.look[keyPath: path] = value } })) {
                ForEach(Value.allCases) { Text(name($0)).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 4)
    }
}

struct CaptionList: View {
    let model: EditorModel
    @State private var editing: Caption?
    @State private var text = ""

    var body: some View {
        let captions = model.project.captions(model.plan)
        List(captions, id: \.start) { caption in
            Button {
                model.pause()
                model.seek(caption.start)
                text = line(caption)
                editing = caption
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(clock(caption.start)).font(.footnote.monospacedDigit()).foregroundStyle(Color.muted)
                    Text(line(caption)).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                }
            }
            .listRowBackground(Color.frost)
        }
        .glassForm()
        .navigationTitle("Captions").navigationBarTitleDisplayMode(.inline)
        .popup { $0.alert("Correct this caption", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { caption in
            TextField("Caption", text: $text)
            Button("Save") { model.update { $0.rewrite(caption.parts.map(\.id), as: text) } }.keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This changes the caption only. The cut stays the same.") } }
    }

    private func line(_ caption: Caption) -> String {
        caption.parts.compactMap { part in model.project.take.words.first { $0.id == part.id }.map(model.edits.text) }.joined(separator: " ")
    }
}

struct ExportSheet: View {
    enum Next { case check, files, shorts, cover, another }
    let model: EditorModel
    /// Closes this sheet and opens another in its place.
    let open: (Next) -> Void
    @State private var subtitles: URL?
    @State private var subtitleProblem = false
    @State private var photosNote = ""
    @State private var retrying = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("export4K") private var large = false
    /// How tall everything on it is.
    @State private var needs = 0.0

    var body: some View {
        ScrollView { VStack(spacing: 18) {
            switch model.export {
            case .idle:
                title("Save your video", "\(clock(model.cutLength)) long, as an MP4\(onMac ? "" : " in Photos").")
                if model.sharpest > 1080 {
                    Picker("Quality", selection: $large) { Text("1080p").tag(false); Text("4K, larger file").tag(true) }.pickerStyle(.segmented)
                }
                Button { start() } label: { Text("Save video").font(.headline).foregroundStyle(Color.onWalnut).frame(maxWidth: .infinity, minHeight: 34) }.mainButton().controlSize(.large)
                VStack(spacing: 0) {
                    row("Check the cut first", "checkmark.seal") { open(.check) }
                    Divider()
                    row("Other sizes or split files", "rectangle.split.3x1") { open(.files) }
                    if model.project.take.hasWords {
                        Divider()
                        if let subtitles {
                            ShareLink(item: subtitles) { rowLabel("Share subtitles file", "square.and.arrow.up") }.quietButton()
                        } else {
                            row(subtitleProblem ? "Couldn't save subtitles. Try again" : "Make a subtitles file (SRT)", "captions.bubble") { makeSubtitles() }
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: 20)).card(20)
                Button { dismiss() } label: { Text("Cancel").frame(minWidth: 88, minHeight: 44).contentShape(.rect) }
            case .working(let done):
                Beaver(mood: .cutting, height: 96).padding(.top, 16)
                title("Saving your video", "Keep LineCut open until this finishes.")
                ProgressView(value: done).tint(.brass).accessibilityLabel("Export progress")
                    .saysOnReturn { "Still saving your video, \(Int(done * 100)) percent" }
                Button("Cancel") { model.cancelExport(); dismiss() }.plainButton()
            case .done(let url, _) where onMac:
                Beaver(mood: .happy, height: 96).padding(.top, 6)
                title("Your video is ready", "\(clock(model.cutLength)) long. Choose where to keep it.")
                SaveToFolder(url: url) { model.markExported() }
                HStack(spacing: 12) {
                    Button { Task { photosNote = photosAnswer(await model.addExportToPhotos(url)) } } label: { Label("Add to Photos", systemImage: "photo") }.plainButton()
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }.plainButton()
                }
                if !photosNote.isEmpty { Text(photosNote).font(.subheadline).foregroundStyle(Color.muted).multilineTextAlignment(.center) }
                next
                Button { dismiss() } label: { Text("Done").frame(minWidth: 88, minHeight: 44).contentShape(.rect) }
            case .done(let url, let inPhotos):
                let saved = inPhotos == .saved
                Beaver(mood: .happy, height: 96).padding(.top, 6)
                title(saved ? "Saved to Photos" : "Your video is ready",
                      saved ? (model.project.template == nil ? "\(clock(model.cutLength)) long, cut from \(clock(model.rawLength))." : "\(clock(model.cutLength)) long.")
                          : inPhotos == .failed ? "Photos couldn't save it. Free up space and try again, or share the video instead."
                          : "LineCut can't add to Photos. Share the video instead, or allow Photos in Settings.")
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up").foregroundStyle(Color.onWalnut).frame(maxWidth: .infinity, minHeight: 34) }
                    .mainButton().controlSize(.large)
                if inPhotos == .failed {
                    Button { retrying = true; Task { await model.addExportToPhotos(url); retrying = false } } label: { Text("Try Photos again").frame(minHeight: 44).contentShape(.rect) }.dims().disabled(retrying)
                } else if !saved, let settings = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: settings) }
                next
                Button { dismiss() } label: { Text("Done").frame(minWidth: 88, minHeight: 44).contentShape(.rect) }
            case .failed(let why):
                title("That didn't save", why)
                Button { start() } label: { Text("Try again").foregroundStyle(Color.onWalnut) }.mainButton().controlSize(.large)
                Button { dismiss() } label: { Text("Close").frame(minWidth: 88, minHeight: 44).contentShape(.rect) }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Double.self) { $0.size.height } action: { needs = $0 } }
        .scrollBounceBehavior(.basedOnSize)
        .dimSheet()
        // Half a screen, or as much more as it takes to show Done.
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [!onMac && needs > halfPage ? .height(needs) : .medium, .large])
        .fitsMac(height: isDone ? 600 : 440)
        .onDisappear { if let subtitles { ProjectStore.removeExport(subtitles) } }
        .sensoryFeedback(trigger: model.export) { _, now in if case .done = now { .success } else { nil } }
    }

    private var isDone: Bool { if case .done = model.export { true } else { false } }

    private func photosAnswer(_ result: Library.InPhotos) -> String {
        switch result {
        case .saved: "Added to Photos."
        case .failed: "Photos couldn't save it. Free up space, then try again."
        case .notTried, .notAllowed: "LineCut can't add to Photos. Allow it in System Settings, under Privacy."
        }
    }

    /// What people often do with a finished video. Done stays the way out.
    private var next: some View {
        VStack(spacing: 0) {
            if model.project.template == nil, model.project.take.hasWords, model.cutLength >= 20 {
                row("Make a short from this", "iphone") { open(.shorts) }
                Divider()
            }
            if model.project.cover == nil {
                row("Make a cover", "photo.badge.plus") { open(.cover) }
                Divider()
            }
            row("Edit another video", "plus.rectangle.on.rectangle") { open(.another) }
        }
        .clipShape(.rect(cornerRadius: 20)).card(20)
    }

    private func row(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { rowLabel(title, symbol) }.quietButton()
    }

    private func rowLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            // Very large text needs the room.
            if !textSize.isAccessibilitySize { Image(systemName: symbol).foregroundStyle(Color.brass).frame(width: 24).accessibilityHidden(true) }
            Text(title).multilineTextAlignment(.leading).foregroundStyle(Color.ink)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.muted).accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 48).contentShape(.rect)
    }

    private func makeSubtitles() {
        do {
            let url = try ProjectStore.exportURL("LineCut captions.srt")
            try model.project.subtitleText().write(to: url, atomically: true, encoding: .utf8)
            (subtitles, subtitleProblem) = (url, false)
        } catch { subtitleProblem = true }
    }

    private func start() { model.startExport(shortSide: large && model.sharpest > 1080 ? 2160 : 1080) }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(text).font(.display(.title2)).foregroundStyle(Color.ink)
            Text(detail).foregroundStyle(Color.muted)
        }
        .multilineTextAlignment(.center)
    }
}
