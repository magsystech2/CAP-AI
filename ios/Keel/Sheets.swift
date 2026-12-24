import KeelCore
import SwiftUI

struct CaptionSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if model.project.look.style != .off {
                    Section { NavigationLink { CaptionList(model: model) } label: { Label("Read and correct captions", systemImage: "text.bubble") } }
                }
                Section {
                    choice("Style", \.style) { style in
                        switch style { case .off: "Off"; case .clean: "Clean"; case .block: "Block"; case .pop: "Pop" }
                    }
                } footer: { Text("Pop lights up each word as it is said.") }
                if model.project.look.style != .off {
                    Section {
                        choice("Position", \.place) { $0.rawValue.capitalized }
                        choice("Size", \.size) { $0.rawValue.capitalized }
                        Picker("Font", selection: Binding(get: { model.project.look.face }, set: { face in model.update { $0.look.face = face } })) { ForEach(Face.allCases) { Text($0.rawValue.capitalized).tag($0) } }
                        choice("Highlight color, for Pop", \.accent) { $0.rawValue.capitalized }
                        Stepper("Up to \(model.project.look.perLine) words at a time", value: Binding(
                            get: { model.project.look.perLine }, set: { count in model.update("line") { $0.look.perLine = count } }), in: 1...8)
                        Toggle("All capitals", isOn: Binding(get: { model.project.look.capitals }, set: { on in model.update { $0.look.capitals = on } }))
                    } footer: { Text("Captions stay clear of the buttons TikTok and Reels put on the right. To correct a word, hold it in the transcript.") }
                }
            }
            .navigationTitle("Captions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
        }
        .navigationTitle("Captions").navigationBarTitleDisplayMode(.inline)
        .alert("Correct this caption", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { caption in
            TextField("Caption", text: $text)
            Button("Save") { model.update { $0.rewrite(caption.parts.map(\.id), as: text) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This changes the caption only. The cut stays the same.") }
    }

    private func line(_ caption: Caption) -> String {
        caption.parts.compactMap { part in model.project.take.words.first { $0.id == part.id }.map(model.edits.text) }.joined(separator: " ")
    }
}

struct ExportSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("export4K") private var large = false

    var body: some View {
        VStack(spacing: 18) {
            switch model.export {
            case .idle:
                title("Save your video", "\(clock(model.cutLength)) long, as an MP4 in Photos.")
                if model.sharpest > 1080 {
                    Picker("Quality", selection: $large) { Text("1080p").tag(false); Text("4K, larger file").tag(true) }.pickerStyle(.segmented)
                }
                Button { start() } label: { Text("Save video").foregroundStyle(Color.paper).frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent).controlSize(.large)
                Button("Cancel") { dismiss() }.frame(minHeight: 44)
            case .working(let done):
                title("Saving your video", "Keep CapAI open until this finishes.")
                ProgressView(value: done).tint(.brass).accessibilityLabel("Export progress")
                Button("Cancel") { model.cancelExport(); dismiss() }.buttonStyle(.bordered).controlSize(.large)
            case .done(let url, let inPhotos):
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(Color.brass).accessibilityHidden(true)
                title(inPhotos ? "Saved to Photos" : "Your video is ready",
                      inPhotos ? "\(clock(model.cutLength)) long, cut from \(clock(model.rawLength))."
                               : "CapAI can't add to Photos. Share the video instead, or allow Photos in Settings.")
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up").foregroundStyle(Color.paper).frame(maxWidth: .infinity, minHeight: 34) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                if !inPhotos, let settings = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: settings) }
                Button("Done") { dismiss() }.frame(minHeight: 44)
            case .failed(let why):
                title("That didn't save", why)
                Button { start() } label: { Text("Try again").foregroundStyle(Color.paper) }.buttonStyle(.borderedProminent).controlSize(.large)
                Button("Close") { dismiss() }.frame(minHeight: 44)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .presentationDetents([.medium])
        .sensoryFeedback(trigger: model.export) { _, now in if case .done = now { .success } else { nil } }
    }

    private func start() { model.startExport(shortSide: large && model.sharpest > 1080 ? 2160 : 1080) }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(text).font(.title2.weight(.semibold)).fontDesign(.serif).foregroundStyle(Color.ink)
            Text(detail).foregroundStyle(Color.muted).multilineTextAlignment(.center)
        }
    }
}
