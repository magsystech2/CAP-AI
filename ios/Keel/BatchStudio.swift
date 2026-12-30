import KeelCore
import QuickLook
import SwiftUI

struct BatchStudio: View {
    let projects: [Project]
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Split.whole
    @State private var count = 3
    @State private var seconds = 60
    @State private var format = OutputView.Format.current
    @State private var resolution = 1080
    @State private var matchStyle = false
    @State private var jobs: [BatchOutput] = []
    @State private var results: [UUID: [URL]] = [:]
    @State private var errors: [UUID: String] = [:]
    @State private var active: UUID?
    @State private var progress = 0.0
    @State private var run = UUID()
    @State private var task: Task<Void, Never>?
    @State private var stopping = false
    @State private var preview: URL?
    @State private var confirmClose = false

    private enum Split: String, CaseIterable {
        case whole = "Whole", equal = "Equal parts", interval = "By duration"
    }

    private var planned: [BatchOutput] {
        let split: OutputParts
        switch mode {
        case .whole: split = .equal(1)
        case .equal: split = .equal(count)
        case .interval: split = .interval(Double(seconds))
        }
        return projects.filter { !$0.needsReview }.enumerated().map { index, source in
            var copy = source
            switch format {
            case .current: break
            case .square: copy.finish.shape = .square
            case .vertical: copy.finish.shape = .tall
            case .wide: copy.finish.shape = .wide
            }
            if format != .current { copy.finish.whole = false }
            if matchStyle, let first = projects.first(where: { !$0.needsReview }) {
                copy.look = first.look
                copy.finish.brightness = first.finish.brightness
                copy.finish.contrast = first.finish.contrast
                copy.finish.saturation = first.finish.saturation
                copy.finish.warmth = first.finish.warmth
            }
            // In another shape, or with other captions, the titles make room as they do in the editor.
            copy.setApart(since: source)
            return BatchOutput(project: copy, position: index + 1, split: split)
        }
    }

    private var files: [URL] { jobs.flatMap { results[$0.project.id] ?? [] } }
    private var remaining: [BatchOutput] { jobs.filter { results[$0.project.id] == nil } }

    var body: some View {
        NavigationStack {
            Form { Group {
                if jobs.isEmpty { options } else { queue }
            }.listRowBackground(Color.surface) }
            .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle("Multi export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") {
                    if results.isEmpty { dismiss() } else { confirmClose = true }
                }.disabled(task != nil)
            }
            .interactiveDismissDisabled(task != nil || !results.isEmpty)
            .popup { $0.alert("Close without these files?", isPresented: $confirmClose) {
                Button("Close", role: .destructive) { cleanUp(); dismiss() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The videos listed here are removed. Save the ones you want to keep first.") } }
            .quickLookPreview($preview, in: files)
            .onDisappear {
                if preview == nil && task != nil { cleanUp() }
            }
        }
    }

    @ViewBuilder private var options: some View {
        let outputs = planned
        let total = outputs.reduce(0) { $0 + $1.names.count }
        let valid = !outputs.isEmpty && outputs.allSatisfy { !$0.names.isEmpty }
        let waiting = projects.filter(\.needsReview)
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { project in ReviewRow(project: project) { dismiss(); library.wantsReview = project.id }.listRowInsets(EdgeInsets()) }
            } header: { Text("Review first").foregroundStyle(Color.muted) } footer: { Text("These are left out until you have looked at what LineCut cut.").foregroundStyle(Color.muted) }
        }
        Section {
            Picker("Split", selection: $mode) {
                ForEach(Split.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if mode == .equal { Stepper("\(count) parts each", value: $count, in: 2...120) }
            if mode == .interval {
                Stepper("Every \(seconds) seconds", value: $seconds, in: 1...3600)
                Picker("Quick durations", selection: $seconds) {
                    ForEach(Array(Set([15, 30, 60, 90, 180, 300, seconds])).sorted(), id: \.self) {
                        Text("\($0)s").tag($0)
                    }
                }
            }
        } header: { Text("Split each project").foregroundStyle(Color.muted) }
        Section {
            Picker("Frame", selection: $format) {
                ForEach(OutputView.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Short side up to", selection: $resolution) {
                Text("720p").tag(720)
                Text("1080p").tag(1080)
            }
            if let first = projects.first(where: { !$0.needsReview }), outputs.count > 1 {
                Toggle("Match captions and color to “\(first.title)”", isOn: $matchStyle)
            }
            Text("Applies to exported copies only. Each project keeps its own cuts and audio.").font(.footnote).foregroundStyle(Color.muted)
        } header: { Text("Apply to all").foregroundStyle(Color.muted) }
        Section {
            ForEach(outputs, id: \.project.id) { item in
                if item.names.isEmpty {
                    Text("\(item.project.title) needs 1–120 files of at least 0.1 seconds each. Adjust the split.").foregroundStyle(.red)
                } else {
                    DisclosureGroup("\(item.project.title) · \(item.names.count) MP4") {
                        ForEach(item.names.indices, id: \.self) { i in
                            let part = item.ranges[i]
                            Text(item.names[i]).font(.subheadline)
                            Text(clock(part.lowerBound) + " – " + clock(part.upperBound)).font(.caption.monospacedDigit())
                        }
                    }
                }
            }
        } header: { Text("Output plan").foregroundStyle(Color.muted) }
        Section {
            Button {
                jobs = outputs
                start(outputs)
            } label: {
                Text("Export all · \(total) MP4").foregroundStyle(valid ? Color.onWalnut : Color.muted)
            }.mainButton().disabled(!valid)
        } footer: {
            Text("Keep LineCut open. Preview and save your files after rendering.").foregroundStyle(Color.muted)
        }
    }

    @ViewBuilder private var queue: some View {
        let ready = files
        let total = jobs.reduce(0) { $0 + $1.names.count }
        Section {
            if task != nil {
                if let current = jobs.first(where: { $0.project.id == active }) {
                    ProgressView(value: progress) {
                        Text(current.project.title).fewLines(1)
                    } currentValueLabel: {
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                    }
                }
                Button(stopping ? "Stopping…" : "Stop and keep finished projects", role: .cancel) {
                    stopping = true
                    task?.cancel()
                }.dims().disabled(stopping)
            } else {
                if !remaining.isEmpty {
                    Button("Retry unfinished projects (\(remaining.count))") { start(remaining) }
                }
                if !ready.isEmpty {
                    ShareLink(items: ready, preview: { url in
                        SharePreview(url.lastPathComponent, image: Image(systemName: "film"))
                    }) { Label(ready.count == 1 ? "Share or save 1 file" : "Share or save \(ready.count) files", systemImage: "square.and.arrow.up") }
                    Text(onMac ? "Click a file to preview it. Save your files before closing." : "Tap a file to preview it. Save to Files before closing.").font(.footnote).foregroundStyle(Color.muted)
                } else {
                    Button("Change settings") { jobs = []; errors = [:] }
                }
            }
        } header: { Text("\(ready.count) of \(total) files ready").foregroundStyle(Color.muted) }
        ForEach(jobs, id: \.project.id) { job in
            let id = job.project.id
            Section(job.project.title) {
                if let urls = results[id] {
                    ForEach(urls, id: \.self) { url in
                        Button { preview = url } label: {
                            Label(url.lastPathComponent, systemImage: "play.circle")
                        }.dims(icon: true).disabled(task != nil)
                    }
                } else if active == id {
                    Text("Rendering · \(job.names.count) MP4")
                } else if let error = errors[id] {
                    Text(error).foregroundStyle(.red)
                    Button("Retry project") { start([job]) }.dims().disabled(task != nil)
                } else {
                    Text(task == nil ? "Stopped" : "Queued").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func start(_ pending: [BatchOutput]) {
        guard task == nil else { return }
        let token = UUID()
        run = token
        stopping = false
        progress = 0
        for job in pending { errors[job.project.id] = nil }
        task = Task { @MainActor in
            let previous = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = previous
                if token == run { active = nil; task = nil }
            }
            for job in pending {
                guard !Task.isCancelled, token == run else { return }
                let project = job.project
                let id = project.id
                let folder = library.folder(project)
                active = id
                progress = 0
                do {
                    let painter = CaptionPainter(project, plan: project.plan, folder: folder)
                    let urls = try await Away.finish("files") { try await job.render(folder: folder, painter: painter, shortSide: Double(resolution)) { value in
                        Task { @MainActor in
                            if token == run && active == id { progress = max(progress, value) }
                        }
                    } }
                    guard token == run else {
                        if let url = urls.first { ProjectStore.removeExport(url) }
                        return
                    }
                    results[id] = urls
                } catch {
                    guard !Task.isCancelled, token == run else { return }
                    errors[id] = error.localizedDescription
                }
            }
        }
    }

    private func cleanUp() {
        run = UUID()
        task?.cancel()
        for group in results.values {
            if let url = group.first { ProjectStore.removeExport(url) }
        }
        results = [:]
    }
}
