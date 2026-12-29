import AVFoundation
import KeelCore
import PhotosUI
import SwiftUI

struct ReviewTools: View {
    let model: EditorModel
    @State private var report: CutReview?
    @State private var peaks: [String] = []
    @State private var scanning = false
    @State private var bpm = 120
    @State private var offset = 0.0

    private var nothingPlaced: Bool { model.project.overlays.isEmpty && model.project.videoLayers.isEmpty }

    var body: some View {
        Form { Group {
            Section {
                if let report {
                    LabeledContent("Captions") { Text(String(report.captionCount)).foregroundStyle(Color.muted) }
                    ForEach(report.missing, id: \.self) { name in
                        Label("Missing file · " + name, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                    ForEach(report.warnings, id: \.self) { note in
                        Label(note, systemImage: "exclamationmark.circle")
                    }
                    if report.missing.isEmpty && report.warnings.isEmpty {
                        Label("No problems found", systemImage: "checkmark.circle.fill")
                    }
                } else { ProgressView() }
            } header: { Text("Your cut").foregroundStyle(Color.muted) }
            Section {
                Button("Balance voice and music", systemImage: "slider.horizontal.3") { model.update { $0.balanceSpeech() } }
                Text("Quiets the room between words and lowers the music while you talk.").font(.footnote).foregroundStyle(Color.muted)
                Button(scanning ? "Stop checking" : "Check the recording level", systemImage: "waveform") { scanning.toggle() }
                ForEach(peaks, id: \.self) { Text($0) }
                Text("Checks your original recording, not the finished mix.").font(.footnote).foregroundStyle(Color.muted)
            } header: { Text("Sound").foregroundStyle(Color.muted) }
            Section {
                Stepper("\(bpm) BPM", value: $bpm, in: 30...300)
                Dial(title: "First beat", value: offset, range: 0...2, shown: String(format: "%.2f s", offset)) { offset = $0 }
                Button("Move titles and pictures to the beat", systemImage: "metronome") {
                    model.update { $0.alignGraphics(bpm: Double(bpm), offset: offset) }
                }
                .disabled(nothingPlaced).foregroundStyle(nothingPlaced ? Color.muted.opacity(0.6) : Color.brass)
            } header: { Text("Match titles to a beat").foregroundStyle(Color.muted) }
            if model.canUndo { Button("Undo last edit") { model.undo() } }
        }.listRowBackground(Color.surface) }
        .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle("Quality check")
        .task(id: model.project) {
            let project = model.project
            let folder = model.file("poster.jpg").deletingLastPathComponent()
            let review = await Task.detached { CutReview(project, folder: folder) }.value
            if !Task.isCancelled { report = review }
        }
        .task(id: scanning) {
            guard scanning else { return }
            peaks = []
            for (index, clip) in model.project.clips.enumerated() {
                let label = "Clip \(index + 1) · "
                do {
                    let peak = try await Media.speechPeak(url: model.file(clip.file), duration: clip.info.duration)
                    try Task.checkCancellation()
                    let level = peak == 0 ? "Silent" : String(format: "%.1f dBFS", 20 * log10(peak))
                    peaks.append(label + level + (peak >= 0.99 ? " · Check for clipping" : ""))
                } catch {
                    guard !Task.isCancelled else { return }
                    peaks.append(label + error.localizedDescription)
                }
            }
            scanning = false
        }
    }
}

struct LayerTools: View {
    let model: EditorModel
    @State private var picked: PhotosPickerItem?
    @State private var note = ""
    @State private var anchor: Double?
    @State private var card = TitleCard.hook
    @State private var text = ""
    @FocusState private var typing: Bool
    private var start: Double { anchor ?? model.plan.output(at: model.sourceTime) }

    var body: some View {
        ScrollViewReader { page in form.onChange(of: typing) { _, now in
            // The keyboard would cover the button that adds the title.
            if now, !onMac { Task { try? await Task.sleep(for: .milliseconds(500)); withAnimation { page.scrollTo("add", anchor: .bottom) } } }
        } }
    }

    private func addTitle() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, start < model.cutLength else { return }
        endTyping()
        let time = model.plan.source(at: start)
        model.update { p in
            let title = card.make(text, at: time, face: p.look.face)
            p.overlays.append(title)
        }
        text = ""
        note = "Title added. Adjust it in Text and stickers."
    }

    private var form: some View {
        Form { Group {
            Section {
                if anchor != nil { Button("Use playhead") { anchor = nil } }
                PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) {
                    Label("Add picture-in-picture", systemImage: "pip.enter")
                }.dims(icon: true).disabled(model.project.videoLayers.count >= 3 || start >= model.cutLength || picked != nil)
                Text("Up to three silent layers over the cut. Later layers sit on top.").font(.caption).foregroundStyle(Color.muted)
                if picked != nil { Text("Reading video…") }
            } header: { Text("Insert at " + clock(start)).foregroundStyle(Color.muted) }
            Section {
                Picker("Template", selection: $card) {
                    ForEach(TitleCard.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Title", text: $text, prompt: Text("Title").foregroundStyle(Color.muted))
                    .focused($typing).submitLabel(.done).onSubmit(addTitle)
                Button("Add title", action: addTitle).id("add").dims().disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || start >= model.cutLength)
                Picker("Caption animation", selection: Binding(get: { model.project.look.motion }, set: { value in
                    model.update { $0.look.motion = value }
                })) {
                    ForEach(Motion.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Button("Use compact block captions") { model.update { $0.tidyCaptions() } }
                Button("Highlight each spoken word") { model.update { $0.look.style = .pop; $0.look.perLine = 3 } }
            } header: { Text("Motion titles").foregroundStyle(Color.muted) }
            if !model.project.videoLayers.isEmpty {
                Section {
                    ForEach(model.project.videoLayers) { layer in
                        LayerStrip(layer: layer, duration: model.cutLength) { start in
                            model.update { project in
                                if let i = project.videoLayers.firstIndex(where: { $0.id == layer.id }) {
                                    project.videoLayers[i].start = start
                                }
                            }
                        }
                    }
                } header: { Text("Video tracks · drag to move").foregroundStyle(Color.muted) }
            }
            ForEach(model.project.videoLayers) { layer in controls(layer) }
            if model.project.take.hasWords {
                Section {
                    ForEach(cues, id: \.start) { line in
                        Button(clock(line.start) + " · " + line.text) {
                            anchor = line.start
                            text = line.text
                            note = "Insert point set to " + clock(line.start)
                        }
                    }
                } header: { Text("B-roll cues · choose a phrase to set the insert point").foregroundStyle(Color.muted) }
            }
            if model.canUndo { Button("Undo last edit") { model.undo() } }
        }.listRowBackground(Color.surface) }
        .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).backdrop().messageBar($note).navigationTitle("Layers and titles")
        .task(id: picked) {
            guard let item = picked else { return }
            let time = start
            note = ""
            defer { if !Task.isCancelled { picked = nil } }
            do {
                let url = try await PickedVideo.load(item)()
                defer { try? FileManager.default.removeItem(at: url) }
                let info = try await Media.info(AVURLAsset(url: url))
                try Task.checkCancellation()
                guard time < model.cutLength, model.project.videoLayers.count < 3 else { note = "Choose an earlier point."; return }
                let name = "broll-\(UUID().uuidString).\(url.pathExtension)"
                try FileManager.default.moveItem(at: url, to: model.file(name))
                var layer = InsetVideo(file: name, start: time, length: min(5, info.duration, model.cutLength - time))
                layer.sourceDuration = info.duration
                model.update { $0.videoLayers.append(layer) }
                note = "Added at " + clock(time)
            } catch { if !Task.isCancelled { note = error.localizedDescription } }
        }
    }

    private var cues: [Caption] {
        let lines = model.project.captions(model.plan)
        let matches = lines.filter { $0.text.contains(where: { $0.isNumber }) || $0.text.contains("?") }
        return Array((matches.isEmpty ? lines : matches).prefix(12))
    }

    private func controls(_ layer: InsetVideo) -> some View {
        Section {
            slider(layer, "Start (s)", \.start, 0...max(0.1, model.cutLength - 0.1))
            let available = layer.sourceDuration ?? model.cutLength
            slider(layer, "Source in (s)", \.sourceIn, 0...max(0.01, available - 0.1))
            slider(layer, "Length (s)", \.length, 0.1...max(0.2, min(available - layer.sourceIn, model.cutLength - layer.start)))
            slider(layer, "Scale", \.scale, 0.1...1)
            slider(layer, "Horizontal", \.x, 0...1)
            slider(layer, "Vertical", \.y, 0...1)
            Button("Bring to front") {
                model.update { p in p.videoLayers.removeAll { $0.id == layer.id }; p.videoLayers.append(layer) }
            }
            Button("Remove video layer", role: .destructive) { model.update { $0.videoLayers.removeAll { $0.id == layer.id } } }
        } header: { Text("Video · " + clock(layer.start)).foregroundStyle(Color.muted) }
    }

    private func slider(_ layer: InsetVideo, _ title: String, _ path: WritableKeyPath<InsetVideo, Double>, _ range: ClosedRange<Double>) -> some View {
        let value = min(range.upperBound, max(range.lowerBound, layer[keyPath: path]))
        return Dial(title: title, value: value, range: range, shown: String(format: "%.2f", value)) { newValue in
            model.update(layer.id.uuidString + title) { p in
                if let i = p.videoLayers.firstIndex(where: { $0.id == layer.id }) {
                    var current = p.videoLayers[i]
                    current[keyPath: path] = newValue
                    if let duration = current.sourceDuration { current.length = min(current.length, max(0.1, duration - current.sourceIn)) }
                    p.videoLayers[i] = current
                }
            }
        }
    }
}

private struct LayerStrip: View {
    let layer: InsetVideo
    let duration: Double
    let move: (Double) -> Void
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let unit = Double(proxy.size.width) / max(duration, 0.1)
            let end = max(0, duration - min(layer.length, duration))
            let start = drag == 0 ? layer.start : min(end, max(0, layer.start + Double(drag) / max(unit, 0.01)))
            let width = max(0, min(Double(proxy.size.width) - start * unit, max(4, layer.length * unit)))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(Color.brassSoft)
                RoundedRectangle(cornerRadius: 8).fill(Color.brass)
                    .frame(width: width).offset(x: start * unit)
                Text(clock(start)).font(.caption.bold().monospacedDigit())
                    .padding(4).background(.regularMaterial, in: Capsule()).padding(.leading, 6)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in state = value.translation.width }
                .onEnded { value in move(min(end, max(0, layer.start + Double(value.translation.width) / max(unit, 0.01)))) })
        }.frame(height: 44)
    }
}
