import AVFoundation
import KeelCore
import PhotosUI
import SwiftUI

struct ReviewTools: View {
    let model: EditorModel
    @State private var report: CutReview?
    @State private var peaks: [String] = []
    @State private var scanning = false
    @State private var detecting = false
    @State private var beatNote = ""
    @State private var bpm = 120
    @State private var offset = 0.0

    var body: some View {
        Form {
            Section("Timeline and media") {
                if let report {
                    LabeledContent("Caption phrases", value: String(report.captionCount))
                    ForEach(report.missing, id: \.self) { name in
                        Label("Missing file · " + name, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                    ForEach(report.warnings, id: \.self) { note in
                        Label(note, systemImage: "exclamationmark.circle")
                    }
                    if report.missing.isEmpty && report.warnings.isEmpty {
                        Label("No timeline warnings", systemImage: "checkmark.circle").foregroundStyle(.green)
                    }
                } else { ProgressView() }
            }
            Section("Speech mix") {
                Button("Balance speech and background music") { model.update { $0.balanceSpeech() } }
                Text("Reduces room tone in speech gaps, turns on music ducking and caps music at 28%.").font(.caption)
                if model.project.finish.quietPauses == true && model.project.hasTranscript {
                    let amount = 1 - (model.project.finish.gapLevel ?? 0.2)
                    Dial(title: "Reduce noise in pauses", value: amount, range: 0...1, shown: "\(Int(amount * 100))%") { value in
                        model.update("gapLevel") { $0.finish.gapLevel = 1 - value }
                    }
                }
                Button(scanning ? "Stop scan" : "Scan original audio") { scanning.toggle() }
                ForEach(peaks, id: \.self) { Text($0) }
                Text("Sample peaks use the original 16 kHz mono downmix. They do not measure the final mix.").font(.caption)
            }
            Section("Align graphics to a beat") {
                if let music = model.project.sounds.first(where: { $0.kind == .music }) {
                    Button(detecting ? "Cancel detection" : "Find beat in " + music.title) { detecting.toggle() }
                        .task(id: detecting) {
                            guard detecting else { return }
                            defer { detecting = false }
                            let estimate = try? await PulseEstimate.analyze(model.file(music.file))
                            guard !Task.isCancelled else { return }
                            if let estimate {
                                bpm = estimate.bpm
                                offset = estimate.offset
                                beatNote = "Estimated tempo. Check it before snapping."
                            } else { beatNote = "No steady beat found. Set the tempo manually." }
                        }
                    if !beatNote.isEmpty { Text(beatNote).font(.caption) }
                }
                Stepper("\(bpm) BPM", value: $bpm, in: 30...300)
                Dial(title: "First beat", value: offset, range: 0...2, shown: String(format: "%.2f s", offset)) { offset = $0 }
                Button("Snap titles, images and inset videos") {
                    model.update { $0.alignGraphics(bpm: Double(bpm), offset: offset) }
                }.disabled(model.project.overlays.isEmpty && model.project.videoLayers.isEmpty)
            }
            if model.canUndo { Button("Undo last edit") { model.undo() } }
        }
        .navigationTitle("Quality check")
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
    private var start: Double { anchor ?? model.plan.output(at: model.sourceTime) }

    var body: some View {
        Form {
            Section("Insert at " + clock(start)) {
                if anchor != nil { Button("Use playhead") { anchor = nil } }
                PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) {
                    Label("Add picture-in-picture", systemImage: "pip.enter")
                }.disabled(model.project.videoLayers.count >= 3 || start >= model.cutLength || picked != nil)
                Text("Up to three silent layers over the cut. Later layers sit on top.").font(.caption)
                if !note.isEmpty { Text(note) }
            }
            Section("Motion titles") {
                Picker("Template", selection: $card) {
                    ForEach(TitleCard.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Title", text: $text)
                Button("Add title") {
                    let time = model.plan.source(at: start)
                    model.update { p in
                        let title = card.make(text, at: time, face: p.look.face)
                        p.overlays.append(title)
                    }
                    text = ""
                    note = "Title added. Adjust it in Text and stickers."
                }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || start >= model.cutLength)
                Picker("Caption animation", selection: Binding(get: { model.project.look.motion }, set: { value in
                    model.update { $0.look.motion = value }
                })) {
                    ForEach(Motion.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Button("Use compact block captions") { model.update { $0.tidyCaptions() } }
                Button("Highlight each spoken word") { model.update { $0.look.style = .pop; $0.look.perLine = 3 } }
            }
            if !model.project.videoLayers.isEmpty {
                Section("Video tracks · drag to move") {
                    ForEach(model.project.videoLayers) { layer in
                        LayerStrip(layer: layer, duration: model.cutLength) { start in
                            model.update { project in
                                if let i = project.videoLayers.firstIndex(where: { $0.id == layer.id }) {
                                    project.videoLayers[i].start = start
                                }
                            }
                        }
                    }
                }
            }
            ForEach(model.project.videoLayers) { layer in controls(layer) }
            if model.project.take.hasWords {
                Section("B-roll cues · choose a phrase to set the insert point") {
                    ForEach(cues, id: \.start) { line in
                        Button(clock(line.start) + " · " + line.text) {
                            anchor = line.start
                            text = line.text
                            note = "Insert point set to " + clock(line.start)
                        }
                    }
                }
            }
            if model.canUndo { Button("Undo last edit") { model.undo() } }
        }
        .navigationTitle("Layers and titles")
        .task(id: picked) {
            guard let item = picked else { return }
            let time = start
            note = "Reading video…"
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
        Section("Video · " + clock(layer.start)) {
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
        }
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
