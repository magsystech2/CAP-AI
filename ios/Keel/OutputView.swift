import SwiftUI
import KeelCore

struct OutputView: View {
    enum Mode: String, CaseIterable { case full = "Single file", equal = "Equal parts", interval = "By duration", chapters = "Chapters" }
    enum Format: String, CaseIterable {
        case current = "As edited", vertical = "Reels / Shorts · 9:16", wide = "YouTube · 16:9", square = "Square · 1:1"
    }
    let model: EditorModel
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.full
    @State private var format = Format.current
    @State private var resolution = 1080
    @State private var count = 3
    @State private var interval = 60
    @State private var markers: [Double] = []
    @State private var mark = 1.0
    @State private var files: [URL] = []
    @State private var task: Task<Void, Never>?
    @State private var run = UUID()
    @State private var progress = 0.0
    @State private var error = ""

    private var split: OutputParts {
        switch mode {
        case .full: .equal(1)
        case .equal: .equal(count)
        case .interval: .interval(Double(interval))
        case .chapters: .chapters(markers)
        }
    }

    private var estimate: String {
        let rate = resolution == 720 ? 5.0 : 10.0
        let bytes = model.cutLength * rate * 125_000
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                if !files.isEmpty {
                    Section {
                        ShareLink(items: files, preview: { url in
                            SharePreview(url.lastPathComponent, image: Image(systemName: "film"))
                        }) { Label("Share all or save to Files", systemImage: "square.and.arrow.up") }
                        ForEach(files, id: \.self) { url in ShareLink(item: url, subject: Text(url.lastPathComponent)) { Text(url.lastPathComponent) } }
                    } header: { Text("Ready to share").foregroundStyle(Color.muted) }
                    Text("Save your files before closing. Temporary copies are removed when you leave.")
                } else if task != nil {
                    Section {
                        ProgressView(value: progress).accessibilityLabel("Export progress")
                            .saysOnReturn { "Still preparing your files, \(Int(progress * 100)) percent" }
                        Button("Cancel", role: .cancel) { task?.cancel() }
                    } header: { Text("Preparing files").foregroundStyle(Color.muted) }
                } else {
                    options
                }
            }.listRowBackground(Color.surface) }
            .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle("Export files")
            .toolbar { Button("Done") { dismiss() }.disabled(task != nil) }
            .interactiveDismissDisabled(task != nil)
            .onDisappear {
                run = UUID()
                task?.cancel()
                if let file = files.first { ProjectStore.removeExport(file) }
            }
        }
    }

    @ViewBuilder private var options: some View {
        let ranges = split.ranges(duration: model.cutLength)
        Section {
            Picker("Frame", selection: $format) {
                ForEach(Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if format != .current { Text("Centers the crop around the clip’s focus. Your project stays unchanged.") }
            Picker("Short side up to", selection: $resolution) {
                Text("720p").tag(720)
                Text("1080p").tag(1080)
            }
            Text("About " + estimate + ". The real size can differ.").font(.footnote).foregroundStyle(Color.muted)
        } header: { Text("Edited cut · " + clock(model.cutLength)).foregroundStyle(Color.muted) }
        Section {
            Picker("Output", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if mode == .equal { Stepper("\(count) parts", value: $count, in: 2...120) }
            if mode == .interval { Stepper("Every \(interval) seconds", value: $interval, in: 1...3600) }
            if mode == .chapters {
                Slider(value: $mark, in: 0...max(1, model.cutLength), step: 1)
                Button("Add boundary at " + clock(mark)) { markers.append(mark); markers.sort() }
                    .dims().disabled(mark <= 0 || mark >= model.cutLength || markers.contains(mark) || markers.count >= 119)
                ForEach(markers, id: \.self) { time in
                    Button("Remove " + clock(time), role: .destructive) { markers.removeAll { $0 == time } }
                }
            }
        } header: { Text("Split").foregroundStyle(Color.muted) }
        Section {
            if ranges.isEmpty {
                Text("Choose up to 120 files, each at least 0.1 seconds long.")
            } else {
                Button { render() } label: { Text("Create \(ranges.count) MP4 " + (ranges.count == 1 ? "file" : "files")).font(.headline).foregroundStyle(Color.onWalnut).frame(maxWidth: .infinity, minHeight: 34) }
                    .mainButton().controlSize(.large).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .disabled(mode == .chapters && markers.isEmpty)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
    }

    private func render() {
        guard !model.project.needsReview else { error = "Review the cuts first."; return }
        var project = model.project
        switch format {
        case .current: break
        case .square: project.finish.shape = .square
        case .vertical: project.finish.shape = .tall
        case .wide: project.finish.shape = .wide
        }
        if format != .current { project.finish.whole = false }
        let plan = project.plan, folder = library.folder(project)
        let id = UUID()
        run = id
        progress = 0
        error = ""
        task = Task { @MainActor in
            var first: URL?
            let prior = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = prior
                if run == id { task = nil }
            }
            do {
                let video = try await CutVideo.build(project, plan: plan, folder: folder,
                    painter: CaptionPainter(project, plan: plan, folder: folder),
                    finish: project.finish, sounds: project.sounds, shortSide: Double(resolution))
                let ranges = split.ranges(duration: video.duration)
                guard !ranges.isEmpty else { throw MediaError.exportFailed("Adjust your part lengths.") }
                let base = try ProjectStore.exportURL()
                first = base
                var outputs: [URL] = []
                for (index, range) in ranges.enumerated() {
                    try Task.checkCancellation()
                    let name = String(format: "LineCut-%03d.mp4", index + 1)
                    let url = base.deletingLastPathComponent().appending(path: name)
                    try await Away.finish("files") { try await video.export(to: url, segment: range) { value in
                        Task { @MainActor in
                            if run == id { progress = max(progress, (Double(index) + value) / Double(ranges.count)) }
                        }
                    } }
                    outputs.append(url)
                }
                try Task.checkCancellation()
                files = outputs
                Spoken.say(outputs.count == 1 ? "Your file is ready to share" : "\(outputs.count) files are ready to share")
            } catch let failure {
                if let first { ProjectStore.removeExport(first) }
                if !Task.isCancelled { error = failure.localizedDescription; Spoken.say("That didn't save. \(error)") }
            }
        }
    }
}
