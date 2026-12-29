import StoreKit
import AVFoundation
import KeelCore
import PhotosUI
import SwiftUI

/// The frame every tool sheet shares.
struct ToolSheet<Content: View, Next: View>: View {
    let title: String
    /// What just happened, in sight whichever section the tap was in.
    var message = ""
    /// Changes when the sheet turns to something else, which then starts at its top.
    var page: AnyHashable?
    @ViewBuilder let content: Content
    /// What comes next, in sight however long the page is.
    @ViewBuilder let next: Next
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closePanel) private var closePanel
    @Environment(\.docked) private var docked
    var body: some View {
        NavigationStack {
            // Without its own gray page, the sheet stays glass over the video.
            Form { Group { content }.listRowBackground(Color.frost) }.id(page).glassForm()
                .toolPage(docked)
                .messageBar(message)
                // An empty view by itself would take the whole page.
                .safeAreaInset(edge: .bottom) { if Next.self != EmptyView.self { next } }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { if !docked { DoneItem { if let closePanel { closePanel() } else { dismiss() } } } }
        }
    }
}

extension ToolSheet where Next == EmptyView {
    init(title: String, message: String = "", page: AnyHashable? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, message: message, page: page, content: content) { EmptyView() }
    }
}

extension View {
    /// The same, said to VoiceOver too, and gone after a while.
    func messageBar(_ message: Binding<String>) -> some View {
        messageBar(message.wrappedValue).task(id: message.wrappedValue) {
            guard !message.wrappedValue.isEmpty else { return }
            AccessibilityNotification.Announcement(message.wrappedValue).post()
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { message.wrappedValue = "" }
        }
    }

    /// What just happened, above the bottom edge.
    func messageBar(_ message: String) -> some View {
        safeAreaInset(edge: .bottom) {
            if !message.isEmpty {
                Text(message).font(.subheadline).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6).padding(.vertical, 4).floatingBar()
            }
        }
    }
}

struct Dial: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let shown: String
    let set: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) { Text(shown).foregroundStyle(Color.muted) }.font(.subheadline)
            Slider(value: Binding(get: { value }, set: set), in: range).accessibilityLabel(title).accessibilityValue(shown)
        }
    }
}

/// How loud one sound is in the video.
struct VolumeDial: View {
    let model: EditorModel
    let sound: Sound
    var body: some View {
        Dial(title: "Volume", value: sound.volume, range: 0...1, shown: "\(Int((sound.volume * 100).rounded()))%") { volume in
            model.update("volume") { project in
                if let index = project.sounds.firstIndex(where: { $0.id == sound.id }) { project.sounds[index].volume = volume }
            }
        }
    }
}

// MARK: Scenes

struct SceneSheet: View {
    let model: EditorModel
    @State private var picked: PhotosPickerItem?
    @State private var open: Int?

    var body: some View {
        ToolSheet(title: "Scenes") {
            Section {
                ForEach(model.project.scenes) { scene in row(scene) }
                    .onMove { from, to in model.update { $0.moveScenes(from, to: to) } }
            } footer: { Text("Hold and drag to reorder. \(onMac ? "Click" : "Tap") a scene to trim it. To split one, \(onMac ? "right-click" : "hold") a word in the transcript.").foregroundStyle(Color.muted) }
            Section {
                let adding = model.isAdding
                PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) {
                    HStack {
                        Label(!adding ? "Add another video" : "Reading your video", systemImage: "plus")
                        if adding { Spacer(); ProgressView() }
                    }
                }
                .dims(icon: true).disabled(adding)
                if model.project.edits.scenes != nil {
                    Button("Put scenes back as filmed", systemImage: "arrow.counterclockwise") { model.change { $0.scenes = nil } }
                }
            } footer: { Group { if let note = model.addingNote { Text(note) } else if model.isAdding { Text("You can keep editing. It goes at the end when it's ready.") } }.foregroundStyle(Color.muted) }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            model.startAdding(PickedVideo.load(item))
        }
    }

    @ViewBuilder private func row(_ scene: KeelCore.Scene) -> some View {
        let words = model.project.take.words(in: scene)
        let kept = words.filter { model.kept.contains($0.id) }
        let text = (kept.isEmpty ? words : kept).filter { $0.kind == .word }.map(model.edits.text).joined(separator: " ")
        VStack(alignment: .leading, spacing: 10) {
            Button { open = open == scene.id ? nil : scene.id } label: {
                Text(text.isEmpty ? String(format: "No words, %.1f seconds", words.reduce(0) { $0 + $1.length }) : text).lineLimit(2).multilineTextAlignment(.leading).strikethrough(kept.isEmpty)
                    .foregroundStyle(kept.isEmpty ? Color.muted : Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(.rect)
            }
            if open == scene.id {
                trim("Start", scene.trimStart) { step in model.update("trim") { $0.trim(scene.id, start: step) } }
                trim("End", scene.trimEnd) { step in model.update("trim") { $0.trim(scene.id, end: step) } }
                HStack {
                    Button("Play") { if let first = kept.first { model.play(from: first) } }.dims().disabled(kept.isEmpty)
                    Spacer()
                    Button(kept.isEmpty ? "Put back" : "Remove scene", role: kept.isEmpty ? nil : .destructive) { model.update { $0.keep(scene, kept.isEmpty) } }
                }
                .frame(minHeight: 44)
            }
        }
        .buttonStyle(.borderless)
    }

    private func trim(_ edge: String, _ now: Double, _ step: @escaping (Double) -> Void) -> some View {
        Stepper {
            Text(now == 0 ? "\(edge) as cut" : String(format: now > 0 ? "\(edge) %.1fs shorter" : "\(edge) %.1fs longer", abs(now))).font(.subheadline)
        } onIncrement: { step(0.1) } onDecrement: { step(-0.1) }
            .frame(minHeight: 44)
    }
}

// MARK: Brief

struct BriefSheet: View {
    let model: EditorModel
    @State private var draft: String
    @State private var unsaid: Set<String> = []
    @State private var found = Found()

    /// Worked out beside the page, because an hour of talk takes a moment to go through.
    private struct Found: Sendable {
        var lines: [BriefLine] = []
        /// Lines to check that something cut from the video says better.
        var better: Set<String> = []
        init() {}
        init(_ project: Project) {
            lines = project.briefLines
            better = Set(lines.filter { $0.state == .unsure && project.restoring($0.text) != nil }.map(\.text))
        }
    }

    init(model: EditorModel) { self.model = model; _draft = State(initialValue: model.project.brief) }

    var body: some View {
        let lines = found.lines, more = BriefLine.unchecked(model.project.brief)
        ToolSheet(title: "Must-say lines") {
            if model.project.deferredSpeech == true { Section { ReadWords(model: model) } }
            if !lines.isEmpty {
                Section {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
                } header: { Text(tally(lines)).foregroundStyle(Color.muted) }
                footer: { if more > 0 { Text("Only the first \(BriefLine.limit) are checked. \(more) more \(more == 1 ? "isn't" : "aren't").").foregroundStyle(Color.muted) } }
            }
            Section {
                LinesField(name: "Points you must keep, one per line", text: $draft, lines: 3...10)
                Button("Save") { endTyping(); unsaid = []; model.update { $0.brief = draft.trimmingCharacters(in: .whitespacesAndNewlines) } }
                    .dims().disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines) == model.project.brief)
            } footer: { Text("LineCut looks for each point in your cut. It asks you to check one when a number, a day or a “not” is different, and can put a missing one back.").foregroundStyle(Color.muted) }
        }
        .task(id: model.project) {
            let project = model.project
            let next = await Task.detached(priority: .userInitiated) { Found(project) }.value
            if !Task.isCancelled { found = next }
        }
    }

    private func tally(_ lines: [BriefLine]) -> String {
        let check = lines.count { $0.state == .unsure }
        return "\(lines.count(where: \.isKept)) of \(lines.count) kept" + (check > 0 ? ", \(check) to check" : "")
    }

    private func row(_ line: BriefLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: line.state.symbol).foregroundStyle(line.state == .missing ? Color.muted : Color.brass).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.text).foregroundStyle(Color.ink)
                    if let note = note(line) { Text(note).font(.subheadline).foregroundStyle(line.state == .unsure ? Color.ink : Color.muted) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(line.state.name): \(line.text)")
                .accessibilityValue(note(line) ?? "")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 22) { buttons(line) }
                    VStack(alignment: .leading, spacing: 0) { buttons(line) }
                }
                .font(.subheadline.weight(.medium)).buttonStyle(.borderless).foregroundStyle(Color.brass)
            }
        }
    }

    private func note(_ line: BriefLine) -> String? {
        switch line.state {
        case .kept:
            // Only worth reading when it isn't said word for word.
            guard let heard = line.heard?.text, BriefLine.plain(heard) != BriefLine.plain(line.text) else { return nil }
            return "Said as “\(heard)”"
        case .unsure: return line.heard.map { "Your cut says “\($0.text)”" + (found.better.contains(line.text) ? " A closer one was cut." : "") }
        case .missing: return unsaid.contains(line.text) ? "That line is not in this take." : nil
        }
    }

    @ViewBuilder private func buttons(_ line: BriefLine) -> some View {
        if let heard = line.heard {
            button("Hear it", "play") { model.hear(heard) }.accessibilityHint("Plays the sentence LineCut found")
        }
        if line.state == .unsure {
            button("It's right", "checkmark") { model.agree(line) }.accessibilityHint("Counts this line as kept")
        }
        if line.state == .missing || found.better.contains(line.text) {
            button("Put it back", "arrow.uturn.backward") { if model.putBack(line.text) { unsaid.remove(line.text) } else { unsaid.insert(line.text) } }
        }
    }

    private func button(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { HStack(spacing: 6) { Image(systemName: symbol).accessibilityHidden(true); Text(title) }.frame(minHeight: 44).contentShape(.rect) }
    }
}

private extension BriefLine.State {
    var name: String { switch self { case .kept: "Kept"; case .unsure: "To check"; case .missing: "Missing" } }
    var symbol: String { switch self { case .kept: "checkmark.circle.fill"; case .unsure: "questionmark.circle"; case .missing: "circle.dashed" } }
}

// MARK: Length

struct LengthSheet: View {
    let model: EditorModel
    @State private var working = false
    @State private var result: String?
    @State private var found: (asides: [Shortener.Aside], smart: Bool)?

    var body: some View {
        ToolSheet(title: "Length") {
            if model.project.deferredSpeech == true { Section { ReadWords(model: model) } }
            Section {
                LabeledContent("Now") { Text(clock(model.cutLength)).foregroundStyle(Color.muted) }
                ForEach([15.0, 30, 45, 60], id: \.self) { target in
                    Button("Fit to \(Int(target)) seconds") {
                        working = true
                        Task {
                            guard let smart = await model.shorten(to: target) else { working = false; return }
                            result = model.cutLength > target + 0.05 ? "This is as short as it goes without cutting your last line, your brief or anything locked."
                                : smart ? "Apple's on-device model chose the lines to keep." : "Kept the opening, the ending and the lines that say the most. This \(thisDevice)'s AI model isn't available."
                            working = false
                        }
                    }
                    .dims().disabled(working || model.cutLength <= target)
                }
                Button("Find lines you could drop") {
                    working = true
                    Task { found = await Shortener.asides(model.project); result = nil; working = false }
                }
                .dims().disabled(working)
            } footer: { Text((model.cutLength <= 60 ? "Gray lengths are longer than your cut already is. " : "") + "LineCut drops whole sentences, least important first. Dropped lines stay crossed out in the transcript, so you can \(onMac ? "click" : "tap") them back.").foregroundStyle(Color.muted) }
            if working { HStack { ProgressView(); Text("Choosing lines") } }
            if let result, !working { Section { Text(result); Button("Undo") { model.undo(); self.result = nil } } }
            if let found, !working { asides(found.asides, smart: found.smart) }
        }
    }

    @ViewBuilder private func asides(_ all: [Shortener.Aside], smart: Bool) -> some View {
        let cut = all.filter(model.isCut), left = all.filter { !model.isCut($0) && Shortener.canStillCut($0, from: model.project) }
        Section {
            if left.isEmpty { Text(all.isEmpty ? "Nothing to drop here." : "Nothing more to drop.").foregroundStyle(Color.muted) }
            ForEach(left) { aside in row(aside, "Cut this") { model.set(aside, kept: false) } }
        } header: { Text("Lines you could drop").foregroundStyle(Color.muted) } footer: {
            Group {
                if !all.isEmpty { Text(smart ? "Apple's on-device model ranked these as the least needed." : "These say the least that's new. This \(thisDevice)'s AI model isn't available.") }
            }
            .foregroundStyle(Color.muted)
        }
        if !cut.isEmpty {
            Section { ForEach(cut) { aside in row(aside, "Put it back") { model.set(aside, kept: true) } } } header: { Text("Cut").foregroundStyle(Color.muted) }
        }
    }

    private func row(_ aside: Shortener.Aside, _ title: String, _ act: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(aside.text)
            Button(action: act) { Text(title).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.borderless)
        }
    }
}

// MARK: Text and stickers

struct OverlaySheet: View {
    @Bindable var model: EditorModel
    @State private var photo: PhotosPickerItem?
    @State private var message = ""
    private let stickers = ["🔥", "👇", "✅", "❤️", "😂", "⭐️", "👀", "🛒"]

    var body: some View {
        ToolSheet(title: "Text and stickers", message: message, page: model.placing) {
            if let overlay = model.project.overlays.first(where: { $0.id == model.placing }) { editor(overlay) }
            else {
                Section {
                    Button("Add text", systemImage: "textformat") { model.addText() }
                    // All eight at once. In one row the last ones were out of sight.
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                        ForEach(stickers, id: \.self) { face in
                            Button { model.add(.sticker, face, size: 0.2) } label: { Text(face).font(.title).frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect) }
                                .accessibilityLabel("Add \(face) sticker")
                        }
                    }
                    .quietButton()
                    PhotosPicker(selection: $photo, matching: .images) { Label("Add a photo or logo", systemImage: "photo") }
                } footer: { Text("It appears at the playhead. Drag it on the preview to place it.").foregroundStyle(Color.muted) }
                if !model.project.overlays.isEmpty {
                    Section {
                        ForEach(model.project.overlays) { overlay in
                            Button { model.open(overlay) } label: {
                                LabeledContent { Text(overlay.hold == .all ? "Whole video" : model.project.shown(overlay, in: model.plan).map { "at \(clock($0.start))" } ?? "Picture removed").foregroundStyle(Color.muted) } label: {
                                    // On one line, as several would center themselves and fill the list.
                                    Text(overlay.kind == .photo ? "Photo" : overlay.text.split(whereSeparator: \.isNewline).joined(separator: " ")).lineLimit(3).multilineTextAlignment(.leading)
                                }.padding(.vertical, onMac ? 4 : 0)
                            }
                            .tint(Color.ink)
                        }
                        .onDelete { rows in model.update { $0.overlays.remove(atOffsets: rows) } }
                    } header: { Text("In this video").foregroundStyle(Color.muted) }
                }
            }
        }
        // With the keyboard up the page covers the preview, and further down is how the text looks.
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            message = ""
            Task {
                var data: Data?, why: (any Error)?
                do { data = try await item.handed(Data.self) } catch { why = error }
                guard let data, let image = UIImage(data: data) else { message = PickTrouble.why(1, why); Spoken.say(message); return }
                // Small enough to draw on every frame, and PNG so a logo keeps its clear background.
                let scale = min(1, 1200 / max(image.size.width, image.size.height))
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                let small = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
                let name = "photo-\(UUID().uuidString).png"
                guard (try? small.write(to: model.file(name))) != nil else { return }
                model.add(.photo, file: name, size: 0.35)
            }
        }
    }

    private func set(_ id: UUID, _ key: String, _ edit: @escaping (inout Overlay) -> Void) {
        model.update(key) { project in if let index = project.overlays.firstIndex(where: { $0.id == id }) { edit(&project.overlays[index]) } }
    }

    private func pick<Value: Hashable & CaseIterable & Identifiable & RawRepresentable>(_ title: String, _ now: Value, _ set: @escaping (Value) -> Void) -> some View
        where Value.AllCases: RandomAccessCollection, Value.RawValue == String {
        Picker(title, selection: Binding(get: { now }, set: { endTyping(); set($0) })) { ForEach(Value.allCases) { Text($0.rawValue.capitalized).tag($0) } }
    }

    @ViewBuilder private func editor(_ overlay: Overlay) -> some View {
        Section {
            if overlay.kind == .text {
                LinesField(name: "Text", text: Binding(get: { overlay.text }, set: { text in set(overlay.id, "text") { $0.text = text } }), lines: 1...5, unwritten: EditorModel.newText)
                    .id(overlay.id)
            }
            Toggle("Show for the whole video", isOn: Binding(get: { overlay.hold == .all }, set: { on in endTyping(); model.update { $0.time(overlay.id, whole: on) } }))
            if overlay.hold != .all { OverlayTimes(model: model, overlay: overlay) }
        }
        Section {
            if overlay.kind == .text {
                pick("Font", overlay.face) { face in set(overlay.id, "face") { $0.face = face } }
                pick("Color", overlay.color) { color in set(overlay.id, "tint") { $0.color = color } }
                pick("Background", overlay.back) { back in set(overlay.id, "back") { $0.back = back } }
            }
            MotionPicker(title: "Animation", now: overlay.motion, choices: overlay.kind != .text ? Motion.simple : overlay.back == .photo ? [.none, .words] : Motion.allCases) { motion in
                set(overlay.id, "motion") { $0.motion = motion }
                model.show(overlay.id)
            }
            Dial(title: "Size", value: overlay.size, range: overlay.kind == .text ? 0.04...0.5 : 0.08...0.9, shown: "\(Int(overlay.size * 100))%") { size in set(overlay.id, "size") { $0.size = size } }
            Dial(title: "Position", value: 1 - overlay.y, range: 0.05...0.95, shown: "\(Int((1 - overlay.y) * 100))% up") { y in set(overlay.id, "height") { $0.y = 1 - y } }
        } footer: { Text("Drag on the preview to move it.").foregroundStyle(Color.muted) }
        Section {
            Button("Back to the list") { model.placing = nil }
            Button("Remove \(overlay.kind.rawValue)", role: .destructive) { model.remove() }
        }
    }
}

/// The ways something can come in, with only those that do something for it.
struct MotionPicker: View {
    let title: String, now: Motion, choices: [Motion], set: (Motion) -> Void

    var body: some View {
        // Where words can't come one by one, they fade in.
        Picker(title, selection: Binding(get: { choices.contains(now) ? now : now == .words ? .fade : .none }, set: { endTyping(); set($0) })) {
            ForEach(choices) { Text($0.rawValue.capitalized).tag($0) }
        }
    }
}
extension Motion { static let simple: [Motion] = [.none, .fade, .pop, .rise] }

/// How long it shows, and where it starts and ends. Apart from the rest, as it follows the playhead.
private struct OverlayTimes: View {
    let model: EditorModel
    let overlay: Overlay

    var body: some View {
        let span = model.project.shown(overlay, in: model.plan), start = span?.start ?? 0, length = span?.length ?? overlay.length
        // Nothing starts later than half a second before the end.
        let end = min(model.plan.length, start + length), now = model.cutTime, last = max(0, model.plan.length - 0.5)
        // What really shows: less than its own length when the video ends first.
        Stepper(String(format: "Shows for %.1f seconds", end - start),
                value: Binding(get: { end - start }, set: { length in endTyping(); model.update("length") { $0.time(overlay.id, length: length) } }),
                in: 0.5...max(0.5, model.plan.length - start), step: 0.5)
        edge("Start", at: start, now: min(now, last)) { model.update { $0.time(overlay.id, start: now) } }
        let tooSoon = span == nil || now < start + 0.45
        edge("End", at: end, now: now) { model.update { $0.time(overlay.id, end: now) } }.opacity(tooSoon ? 0.45 : 1).disabled(tooSoon)
    }

    /// Always says where it is now, so a press that changes nothing doesn't look like one that did nothing.
    private func edge(_ side: String, at moment: Double, now: Double, _ set: @escaping () -> Void) -> some View {
        let here = abs(moment - now) < 0.05
        return Button { endTyping(); set() } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    if here { Image(systemName: "checkmark").font(.footnote.weight(.semibold)) }
                    Text(tenths(moment)).monospacedDigit()
                }
                .foregroundStyle(here ? Color.brass : Color.muted)
            } label: { Text(here ? "\(side)s at the playhead" : "\(side) at the playhead") }
        }
        .accessibilityLabel(here ? "\(side)s at the playhead" : "\(side) at the playhead").accessibilityValue(Spoken.tenths(moment))
    }
}

// MARK: Sound

struct SoundSheet: View {
    let model: EditorModel
    @State private var choosing = false
    @State private var recorder: AVAudioRecorder?
    @State private var startedAt = 0.0
    @State private var problem: String?

    var body: some View {
        ToolSheet(title: "Sound") {
            Section {
                NavigationLink { MusicList(model: model) } label: { Label("Music", systemImage: "music.note") }.dims().disabled(recorder != nil)
                NavigationLink { EffectList(model: model) } label: { Label("Sound effects", systemImage: "waveform") }.dims().disabled(recorder != nil)
                Button("Add music from Files", systemImage: "folder") { choosing = true }.dims(icon: true).disabled(recorder != nil)
                Button(recorder == nil ? "Record a voiceover" : "Stop recording", systemImage: recorder == nil ? "mic" : "stop.circle.fill") {
                    if recorder == nil { Task { await record() } } else { finish() }
                }
                .tint(recorder == nil ? Color.brass : .red)
            } footer: { Text(problem ?? "Music plays under the whole video. A voiceover starts at the playhead and turns your take down while it plays. From Files, only use music you have the rights to post.").foregroundStyle(Color.muted) }
            if model.project.template != nil {
                Section { Toggle("Play the sound of your videos", isOn: Binding(get: { model.project.mutesClips != true }, set: { on in model.update { $0.mutesClips = !on } })) }
            }
            if model.project.deferredSpeech == true { Section { ReadWords(model: model) } }
            Section {
                Toggle("Lower music while you talk", isOn: Binding(get: { model.project.finish.duckMusic == true }, set: { on in model.update { $0.finish.duckMusic = on } }))
                Toggle("Quieter room noise in gaps", isOn: Binding(get: { model.project.finish.quietPauses == true }, set: { on in model.update { $0.finish.quietPauses = on } }))
            }
            ForEach(model.project.sounds) { sound in
                Section(sound.title) {
                    VolumeDial(model: model, sound: sound)
                    Button("Remove", role: .destructive) { model.update { $0.sounds.removeAll { $0.id == sound.id }; if sound.isTune { $0.land(on: nil) } } }
                }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result else { return }
            problem = nil
            Task {
                guard let copy = try? await Task.detached(operation: { [folder = model.file("")] in try copyIn(url, to: folder) }).value,
                      let tracks = try? await AVURLAsset(url: copy).loadTracks(withMediaType: .audio), !tracks.isEmpty else {
                    problem = "LineCut couldn't use that file. Try an MP3, M4A or WAV."
                    return
                }
                model.update { $0.sounds.append(Sound(kind: .music, title: url.deletingPathExtension().lastPathComponent, file: copy.lastPathComponent, volume: 0.15)) }
            }
        }
        .interactiveDismissDisabled(recorder != nil)
        .onDisappear { if recorder != nil { finish() } }
    }

    private func record() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = "LineCut can't use the microphone. Allow it in Settings, under LineCut."
            return
        }
        problem = nil
        let session = AVAudioSession.sharedInstance()
        let url = model.file("voice-\(UUID().uuidString).m4a")
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let new = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
            startedAt = model.sourceTime
            guard new.record() else { throw MediaError.unreadable }
            recorder = new
            model.library.unfinished = .recording
            // The picture plays silently so the voice can follow it.
            model.player.isMuted = true
            if !model.isPlaying { model.toggle() }
        } catch {
            try? session.setCategory(.playback, mode: .moviePlayback)
            problem = "Recording didn't start. Close other apps that use the microphone, then try again."
        }
    }

    private func finish() {
        guard let recorder else { return }
        let length = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        if model.library.unfinished == .recording { model.library.unfinished = model.isAdding ? .adding : nil }
        model.pause()
        model.player.isMuted = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        guard length > 0.3 else { return }
        model.update { $0.sounds.append(Sound(kind: .voice, title: "Voiceover", file: recorder.url.lastPathComponent, volume: 1, start: startedAt)) }
    }
}

/// A sound to hear, and a button to add it. With very large text the button goes under the name.
private struct SoundRow: View {
    let name: String
    var mood: String?
    var plays = false
    let action: String
    let hear: () -> Void
    let act: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let big = textSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        layout {
            Button(action: hear) {
                Group { if big { HStack(alignment: .firstTextBaseline, spacing: 12) { icon; words } } else { Label { words } icon: { icon } } }
                    .foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
            }
            .accessibilityLabel("\(plays ? "Stop" : "Play") \(name)").accessibilityValue(mood ?? "")
            Button(action: act) { Text(action).fontWeight(.medium).frame(minWidth: 72, minHeight: 44, alignment: big ? .leading : .trailing).contentShape(.rect) }
                .accessibilityLabel("\(action) \(name)")
        }
        .buttonStyle(.borderless)
    }

    private var icon: some View { Image(systemName: plays ? "stop.circle.fill" : "play.circle") }
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            if let mood { Text(mood).font(.caption).foregroundStyle(Color.muted) }
        }
        .multilineTextAlignment(.leading)
    }
}

/// LineCut's own tunes, to hear and to put under the video.
struct MusicList: View {
    let model: EditorModel
    @State private var player = TunePlayer()
    @State private var failed = false

    private var chosen: String? { model.project.sounds.first(where: \.isTune)?.file }

    var body: some View {
        ScrollViewReader { scroll in List { Group {
            Section { rows(Tune.everyday) } header: {
                if model.project.keepsBeat {
                    Text("Photos land on the beat, so the length of your video changes with the tune.").font(.footnote).foregroundStyle(Color.muted).textCase(nil)
                }
            }
            Section { rows(Tune.southIndian) } header: { Text("South Indian").foregroundStyle(Color.muted) } footer: { Text(failed ? "That tune couldn't be added. Check the space on your device." : "\(onMac ? "Click" : "Tap") a name to hear it. Add puts it under the whole video, in place of the last one. These tunes were made for LineCut, so you can post videos with them.").foregroundStyle(Color.muted) }
        }.listRowBackground(Color.surface) }
        // Its volume is under it, so the tune in the video is in sight right away.
        .onAppear { if let on = Tune.allCases.first(where: isOn) { scroll.scrollTo(on.id, anchor: .center) } } }
        .glassForm()
        .navigationTitle("Music").navigationBarTitleDisplayMode(.inline)
        .onAppear { model.pause() }
        .onDisappear { player.stop() }
    }

    private func isOn(_ tune: Tune) -> Bool { chosen == Sound.tunePrefix + tune.rawValue + ".m4a" }

    private func rows(_ tunes: [Tune]) -> some View {
        ForEach(tunes) { tune in
            let isOn = isOn(tune), plays = player.playing == tune
            SoundRow(name: tune.name, mood: tune.mood, plays: plays, action: isOn ? "Remove" : "Add") {
                if plays { player.stop() } else { player.play(tune) }
            } act: { choose(isOn ? nil : tune) }
            .id(tune.id)
            if isOn, let sound = model.project.sounds.first(where: \.isTune) { VolumeDial(model: model, sound: sound) }
        }
    }

    private func choose(_ tune: Tune?) {
        var changed = model.project
        // Quiet under someone talking, and louder where there is only a picture.
        let volume = changed.template == nil ? 0.15 : changed.mutesClips == true ? 1 : 0.3
        do { if let tune { try tune.add(to: &changed, in: model.file(""), volume: volume) } else { changed.setTune(nil) }; failed = false } catch { failed = true; return }
        changed.land(on: tune?.beat)
        model.update(said: changed.keepsBeat ? "The video is \(Int(changed.plan.length.rounded())) seconds long" : nil) { ($0.sounds, $0.take, $0.beat) = (changed.sounds, changed.take, changed.beat) }
    }
}

struct EffectList: View {
    let model: EditorModel
    @State private var player: AVAudioPlayer?
    @State private var added: Effect?

    var body: some View {
        List { Group {
            Section {
                ForEach(Effect.allCases) { effect in
                    SoundRow(name: effect.rawValue.capitalized, action: added == effect ? "Added" : "Add") { hear(effect) } act: { add(effect) }
                }
            } footer: { Text("\(onMac ? "Click" : "Tap") a name to hear it. Add puts it at the playhead, \(clock(model.time)).").foregroundStyle(Color.muted) }
        }.listRowBackground(Color.surface) }
        .glassForm()
        .navigationTitle("Sound effects").navigationBarTitleDisplayMode(.inline)
        .onAppear { model.pause() }
    }

    private func hear(_ effect: Effect) {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(effect.rawValue).wav")
        guard (try? effect.write(to: url)) != nil else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    private func add(_ effect: Effect) {
        let name = "effect-\(effect.rawValue).wav", url = model.file(name)
        if !FileManager.default.fileExists(atPath: url.path) { guard (try? effect.write(to: url)) != nil else { return } }
        let now = model.sourceTime
        model.update { $0.sounds.append(Sound(kind: .effect, title: effect.rawValue.capitalized, file: name, volume: 0.6, start: now)) }
        added = effect
    }
}

// MARK: Look

/// The shape of the video, chosen by its picture.
struct LayoutSheet: View {
    let model: EditorModel
    @State private var picture: UIImage?

    init(model: EditorModel) {
        self.model = model
        _picture = State(initialValue: UIImage(contentsOfFile: model.library.poster(model.project).path))
    }

    var body: some View {
        let finish = model.project.finish
        ToolSheet(title: EditorView.Tool.layouts.title) {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                    ForEach(Finish.Shape.allCases) { shape in
                        let on = finish.shape == shape
                        Button { model.update { $0.finish.shape = shape } } label: {
                            VStack(spacing: 8) {
                                preview(shape, whole: finish.whole).frame(height: 72).padding(.horizontal, 8)
                                Text(shape.rawValue).font(.footnote.weight(.medium)).foregroundStyle(on ? Color.brass : Color.ink)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(on ? Color.chosen : .clear, in: .rect(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Color.brass : Color.hairline, lineWidth: on ? 1.5 : 1) }.contentShape(.rect)
                        }
                        .quietButton(12).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
            } header: { if onMac { Text("Shape").foregroundStyle(Color.muted) } } footer: { Text("9:16 suits TikTok, Reels and Shorts. 16:9 suits YouTube.").foregroundStyle(Color.muted) }
            Section {
                Picker("Picture", selection: set(\.whole)) { Text("Fill").tag(false); Text("Fit, with bars").tag(true) }
                    .pickerStyle(.segmented).disabled(finish.shape == .original)
                Toggle("Mirror", isOn: set(\.mirror))
            }
        }
    }

    private func preview(_ shape: Finish.Shape, whole: Bool) -> some View {
        let own = picture.map { $0.size.width / max(1, $0.size.height) } ?? 9 / 16
        let ratio: Double = switch shape { case .original: own; case .tall: 9 / 16; case .portrait: 4 / 5; case .square: 1; case .wide: 16 / 9 }
        return Color.black.aspectRatio(ratio, contentMode: .fit)
            .overlay { if let picture { Image(uiImage: picture).resizable().aspectRatio(contentMode: whole ? .fit : .fill) } }
            .clipShape(.rect(cornerRadius: 5)).accessibilityHidden(true)
    }

    private func set<Value>(_ path: WritableKeyPath<Finish, Value>) -> Binding<Value> {
        Binding(get: { model.project.finish[keyPath: path] }, set: { value in model.update { $0.finish[keyPath: path] = value } })
    }
}

struct LookSheet: View {
    let model: EditorModel
    /// The part to show first.
    var focus: EditorStart?

    var body: some View {
        let finish = model.project.finish
        ToolSheet(title: EditorView.Tool.look.title) {
            if focus == .background { background }
            speed
            Section {
                Picker("Zoom", selection: bind(\.zoom)) {
                    Text("Off").tag(Finish.Zoom.off); Text("Punch").tag(Finish.Zoom.punch); Text("Smooth").tag(Finish.Zoom.smooth)
                    Text("Push in").tag(Finish.Zoom.push); Text("Punch and push").tag(Finish.Zoom.both)
                }
                if finish.zoom != .off { Toggle("Stronger zoom", isOn: bind(\.strongZoom)) }
            } footer: { Text("Punch jumps closer at cuts and Smooth eases in, which both hide jumps. Push in moves closer during each shot. Zoom stays on your face.").foregroundStyle(Color.muted) }
            Section {
                Dial(title: "Brightness", value: finish.brightness, range: -0.2...0.2, shown: "\(Int((finish.brightness * 500).rounded()))") { value in model.update("bright") { $0.finish.brightness = value } }
                Dial(title: "Contrast", value: finish.contrast, range: 0.75...1.25, shown: "\(Int(((finish.contrast - 1) * 400).rounded()))") { value in model.update("contrast") { $0.finish.contrast = value } }
                Dial(title: "Color strength", value: finish.saturation, range: 0...2, shown: "\(Int(((finish.saturation - 1) * 100).rounded()))") { value in model.update("color") { $0.finish.saturation = value } }
                Dial(title: "Warmth", value: finish.warmth, range: -1...1, shown: "\(Int((finish.warmth * 100).rounded()))") { value in model.update("warmth") { $0.finish.warmth = value } }
                Button("Reset color") { model.update { $0.finish.resetColor() } }.dims().disabled(finish.hasPlainColor)
            } header: { Text("Color").foregroundStyle(Color.muted) }
            Section {
                Toggle("Grain", isOn: film(\.grain))
                Toggle("Light", isOn: film(\.light))
            } header: { Text("Film").foregroundStyle(Color.muted) } footer: { Text("Grain adds the texture of film. Light adds a warm glow at the edge.").foregroundStyle(Color.muted) }
            if focus != .background { background }
        }
    }

    private func film(_ path: WritableKeyPath<Finish, Bool?>) -> Binding<Bool> {
        Binding(get: { model.project.finish[keyPath: path] == true }, set: { on in model.update { $0.finish[keyPath: path] = on ? true : nil } })
    }

    private var background: some View {
        let finish = model.project.finish
        return Section {
            Picker("Background", selection: Binding(get: { finish.replaceBackground == true ? 2 : finish.portraitBlur == true ? 1 : 0 }, set: { kind in
                model.update { $0.finish.portraitBlur = kind == 1; $0.finish.replaceBackground = kind == 2 }
            })) { Text("As filmed").tag(0); Text("Blurred").tag(1); Text("Black").tag(2) }
        } footer: { Text("Blurred and Black need a person in the picture.").foregroundStyle(Color.muted) }
    }

    private var speed: some View {
        let finish = model.project.finish
        return Section {
            Dial(title: "Speed", value: finish.speed, range: 0.5...2, shown: String(format: "%.2f×", finish.speed)) { speed in
                model.update("speed") { $0.finish.speed = (speed * 20).rounded() / 20 }
            }
        }
    }

    private func bind<Value>(_ path: WritableKeyPath<Finish, Value>) -> Binding<Value> {
        Binding(get: { model.project.finish[keyPath: path] }, set: { value in model.update { $0.finish[keyPath: path] = value } })
    }
}


struct StudioSheet: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let model: EditorModel
    /// Shows this right away, for someone who came to make shorts.
    var focus: EditorStart?
    @AppStorage("creatorStyle.v1") private var style = Data()
    @State private var prompt = ""
    @State private var durationGoal = 0
    @State private var useStyle = false
    @State private var draftTask: Task<Void, Never>?
    @State private var suggesting: Task<Void, Never>?
    @State private var proposal: [StudioAction] = []
    @State private var busy = false
    @State private var message = ""
    @State private var picked: PhotosPickerItem?
    @State private var seconds = 30.0
    @State private var groups: [[Word]] = []
    @State private var ranking: [Int] = []
    @State private var snapshot: Project?
    @State private var layerLength = 5.0
    @State private var asCopy = true

    var body: some View {
        ToolSheet(title: "Creator studio", message: message) {
            if model.project.deferredSpeech == true { Section { ReadWords(model: model) } }
            if focus == .shorts { selections }
            Section { page("Quick choices and drafts", "list.bullet.rectangle") { assistant } }
            Section {
                ForEach([(StudioAction.reel, "iphone"), (.tutorial, "rectangle"), (.review, "bag")], id: \.0.rawValue) { action, symbol in
                    Button { apply([action]) } label: { Label(action.rawValue, systemImage: symbol) }
                }
            } header: { Text("Quick edits").foregroundStyle(Color.muted) } footer: { Text("Each one changes this cut. You can undo it.").foregroundStyle(Color.muted) }
            if model.canUndo { Button("Undo last edit", systemImage: "arrow.uturn.backward") { model.undo() } }
            Section {
                NavigationLink { LayerTools(model: model) } label: { Label("Layers and titles", systemImage: "square.3.layers.3d") }
                page("B-roll", "film") { layer }
            } header: { Text("Add to the picture").foregroundStyle(Color.muted) }
            Section {
                NavigationLink { StoryStudio(model: model) } label: { Label("Story Studio", systemImage: "film.stack") }
                page(model.project.clips.count > 1 ? "Shorts and best take" : "Shorts", AppTool.shorts.symbol) { selections }
            } header: { Text("Make more videos from this").foregroundStyle(Color.muted) }
            Section {
                NavigationLink { CreatorProfiles(model: model) } label: { Label("Creator DNA and brands", systemImage: "paintpalette") }
                page("Saved style", "bookmark") { savedStyle }
            } header: { Text("Your style").foregroundStyle(Color.muted) }
            Section {
                NavigationLink { ReviewTools(model: model) } label: { Label("Quality check and audio", systemImage: "checkmark.seal") }
            } header: { Text("Before you post").foregroundStyle(Color.muted) }
            #if DEBUG
            if let group = Bundle.main.object(forInfoDictionaryKey: "CapAISandboxGroup") as? String, !group.isEmpty {
                NavigationLink("Subscription preview") {
                    SubscriptionStoreView(groupID: group).storeButton(.visible, for: .restorePurchases)
                }
            }
            #endif
        }
        .task(id: message) {
            guard !message.isEmpty else { return }
            AccessibilityNotification.Announcement(message).post()
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { message = "" }
        }
        .onDisappear { draftTask?.cancel(); suggesting?.cancel() }
        .onAppear { model.pause(); model.showsCut = true }
        .onChange(of: model.project) { _, _ in groups = []; ranking = []; snapshot = nil }
    }

    private func page(_ title: String, _ symbol: String, @ViewBuilder _ content: () -> some View) -> some View {
        let content = content()
        return NavigationLink {
            Form { Group { content }.listRowBackground(Color.frost) }.glassForm().messageBar(message).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } label: { Label(title, systemImage: symbol) }
    }

    private var savedStyle: some View {
        Section {
            Button(style.isEmpty ? "Save captions, look and pacing" : "Replace saved style") {
                do { style = try JSONEncoder().encode(CreatorStyle(model.project)); message = "Style saved on this device." }
                catch { message = "Couldn’t save style." }
            }
            if let saved = try? JSONDecoder().decode(CreatorStyle.self, from: style) {
                Button("Apply saved style") { model.update { saved.apply(to: &$0) }; message = "Style applied to this cut." }
            }
        }
    }

    private var assistant: some View {
        Section {
            TextField("What should change?", text: $prompt, prompt: textSize.hint(proposal.isEmpty ? "Try “Vertical with captions”" : "What else should change?", "Your change"), axis: .vertical)
                .submitLabel(.go).asksOnReturn($prompt) { suggest() }.disabled(busy)
            Button(busy ? "Working…" : (proposal.isEmpty ? "Suggest edits" : "Update suggestions")) { suggest() }
                .dims().disabled(busy || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Menu("Quick choices", systemImage: "plus.circle") {
                ForEach(StudioAction.allCases, id: \.rawValue) { action in
                    Button(action.rawValue) {
                        proposal = StudioAction.refining(proposal, with: [action])
                        prompt = ""
                        message = ""
                    }
                }
            }.dims(icon: true).disabled(busy)
            if !proposal.isEmpty {
                ForEach(proposal, id: \.rawValue) { action in
                    Button { proposal.removeAll { $0 == action } } label: {
                        HStack { Text(action.rawValue); Spacer(); Image(systemName: "minus.circle") }
                    }.accessibilityLabel("Remove " + action.rawValue).dims().disabled(busy)
                }
                Button("Apply listed edits here") { apply(proposal); proposal = [] }.dims().disabled(busy || !prompt.isEmpty)
            }
            Picker("Draft length", selection: $durationGoal) {
                Text("Keep length").tag(0)
                ForEach([15, 30, 60], id: \.self) { Text("About \($0)s").tag($0) }
            }.disabled(busy)
            if !style.isEmpty { Toggle("Start with my saved style", isOn: $useStyle).disabled(busy) }
            Text("A draft uses only the listed suggestions and these settings. Review the copy in Projects.").font(.caption).foregroundStyle(Color.muted)
            Button("Create editable draft") { makeDraft() }
                .dims().disabled(busy || !prompt.isEmpty || (proposal.isEmpty && !useStyle && durationGoal == 0))
        }
    }

    private func suggest() {
        guard !busy, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        busy = true
        let request = prompt
        message = ""
        suggesting = Task {
            defer { busy = false }
            do {
                let edits = try await StudioAction.suggest(request)
                guard !Task.isCancelled else { return }
                guard !edits.isEmpty else { message = "No matching edit here. Try a quick choice, or ask for it in Ask LineCut."; return }
                proposal = StudioAction.refining(proposal, with: edits)
                prompt = ""
            } catch {
                if !Task.isCancelled { message = "Suggestions unavailable. Use the quick choices below." }
            }
        }
    }

    private func makeDraft() {
        let original = model.project
        var draft = original
        if useStyle, let saved = try? JSONDecoder().decode(CreatorStyle.self, from: style) {
            saved.apply(to: &draft)
        }
        for action in proposal { action.apply(to: &draft) }
        let goal = Double(durationGoal)
        busy = true
        draftTask = Task { @MainActor in
            defer { busy = false }
            if goal > 0, draft.plan.length > goal {
                let result = await Shortener.fit(draft, to: goal)
                draft.edits = result.edits
            }
            guard !Task.isCancelled, model.project == original else { return }
            if model.saveCopy(title: original.title + " · Draft", { $0 = draft }) {
                message = "Draft created in Projects · " + clock(draft.plan.length)
            } else {
                message = "Couldn’t create draft. Check available storage."
            }
        }
    }

    private func apply(_ actions: [StudioAction]) {
        endTyping()
        model.update { project in
            for action in actions { action.apply(to: &project) }
        }
        message = "Applied to this cut. Review the preview or undo."
    }

    @ViewBuilder private var selections: some View {
        Section {
            Picker("Target seconds", selection: $seconds) {
                ForEach([15, 30, 60], id: \.self) { Text("\($0)").tag(Double($0)) }
            }.onChange(of: seconds) { _, _ in groups = [] }
            Toggle("Save as a new cut", isOn: $asCopy)
            Button("Find short sections") {
                snapshot = model.project
                groups = model.project.shortGroups(seconds: seconds)
                message = groups.isEmpty ? "No spoken sections found." : ""
            }
            ForEach(groups.indices, id: \.self) { i in
                Button("\(asCopy ? "Save" : "Use") \(i + 1) · " + groups[i].prefix(8).map(\.text).joined(separator: " ")) {
                    if asCopy { saveShort(i) } else { select(groups[i], vertical: true) }
                }
            }
        } header: { if model.project.clips.count > 1 { Text("Shorts").foregroundStyle(Color.muted) } } footer: {
            Text(asCopy ? "Each section you choose is saved on the home screen as its own vertical cut. Lengths are approximate."
                        : "The section you choose replaces this cut. Lengths are approximate. Check your brief afterwards.").foregroundStyle(Color.muted)
        }
        if model.project.clips.count > 1 {
            Section {
                Button("Rank recorded clips") { snapshot = model.project; ranking = model.project.rankedTakes() }
                ForEach(ranking, id: \.self) { i in
                    Button("Use clip \(i + 1)") {
                        guard let project = snapshot, project.clips.indices.contains(i) else { return }
                        let clip = project.clips[i]
                        select(project.take.words.filter { $0.start >= clip.start && $0.start < clip.end && model.kept.contains($0.id) }, vertical: false)
                    }
                }
            } header: { Text("Compare takes by brief matches, then fewer fillers and restarts").foregroundStyle(Color.muted) }
        }
    }

    private func isolated(_ words: [Word]) -> Edits? {
        guard snapshot == model.project else { message = "The cut changed. Look for sections again."; return nil }
        let ids = Set(words.map(\.id))
        guard let edits = model.project.isolate(ids) else {
            message = model.project.edits.locked.isSubset(of: ids) ? "There is nothing to play in that part." : "A locked word is outside that part. Unlock it first."
            return nil
        }
        return edits
    }

    private func saveShort(_ index: Int) {
        guard let edits = isolated(groups[index]) else { return }
        let title = "\(model.project.title), short \(index + 1)"
        let saved = model.saveCopy(title: title) { $0.edits = edits; $0.finish.shape = .tall; $0.cutaway = nil; $0.videoLayers = [] }
        message = saved ? "Saved as “\(title)” on the home screen." : "Couldn’t save it. Check your storage."
    }

    private func select(_ words: [Word], vertical: Bool) {
        guard let edits = isolated(words) else { return }
        model.update(by: .fitter) {
            $0.edits = edits
            if vertical { $0.finish.shape = .tall }
        }
        message = "Selection applied. Check overlays, sound and required lines."
    }

    /// Moves or resizes the B-roll, never past the end of the cut.
    private func place(_ layer: Cutaway, start: Double? = nil, length: Double? = nil) {
        model.update("b-roll") { $0.cutaway = Cutaway(file: layer.file, start: start ?? layer.start, length: length ?? layer.length) }
    }

    /// The playhead, or a little before the end when the cut has just finished playing. The player can rest a frame
    /// after the start, which would flash one frame of the main picture first.
    private var playhead: Double { model.time < 0.1 ? 0 : min(model.time, max(0, model.cutLength - 1)) }

    private var layer: some View {
        let layer = model.project.cutaway
        return Section {
            Stepper("Duration \(Int(layer?.length ?? layerLength)) seconds", value: Binding(get: { layer?.length ?? layerLength }, set: { length in
                layerLength = length
                if let layer { place(layer, length: length) }
            }), in: 1...60)
            PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) {
                Text(layer == nil ? "Add video at playhead" : "Replace video at playhead")
            }
            .task(id: picked) {
                guard let item = picked else { return }
                let start = playhead, length = layerLength
                message = "Adding B-roll…"
                do {
                    let url = try await PickedVideo.load(item)()
                    defer { try? FileManager.default.removeItem(at: url) }
                    _ = try await Media.info(AVURLAsset(url: url))
                    try Task.checkCancellation()
                    let name = "broll-\(UUID().uuidString).\(url.pathExtension)"
                    try FileManager.default.moveItem(at: url, to: model.file(name))
                    model.update { $0.cutaway = Cutaway(file: name, start: start, length: length) }
                    message = "B-roll added at \(clock(start))."
                } catch { if !Task.isCancelled { message = Library.explain(error) } }
                // Lets the same video be picked again.
                if !Task.isCancelled { picked = nil }
            }
            if let layer {
                Button("Move to playhead, \(clock(playhead))") { place(layer, start: playhead) }
                Button("Remove B-roll", role: .destructive) { model.update { $0.cutaway = nil } }
            }
        } header: { Text("B-roll over original audio").foregroundStyle(Color.muted) } footer: {
            Group {
                if let layer {
                    Text(layer.start < model.cutLength ? "Starts at \(clock(layer.start)) of the cut. It keeps that time when you edit, so check it afterwards."
                         : "The cut is now shorter than \(clock(layer.start)), so the B-roll doesn’t show. Move it to the playhead.")
                }
            }
            .foregroundStyle(Color.muted)
        }
    }
}
