import SwiftUI
import KeelCore

struct EditConversation: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var plan: [StudioAction] = []
    @State private var request = ""
    @State private var history: [String] = []
    @State private var thinking = false
    @State private var message = ""
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if plan.isEmpty {
                        Text("What would you like to change?").font(.title2.bold())
                    } else {
                        ForEach(history.indices, id: \.self) { i in
                            Text(history[i]).padding(12).background(Color.brassSoft, in: .rect(cornerRadius: 16))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        Text("Your edit").font(.headline)
                        ForEach(plan, id: \.rawValue) { action in
                            HStack {
                                Label(action.rawValue, systemImage: "checkmark").font(.subheadline)
                                Spacer()
                                Button { plan.removeAll { $0 == action } } label: {
                                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                                }.accessibilityLabel("Remove " + action.rawValue)
                            }
                        }
                    }
                    if !message.isEmpty { Text(message).font(.callout).foregroundStyle(Color.muted) }
                    HStack {
                        TextField(plan.isEmpty ? "Try “Make a vertical reel”" : "What else?", text: $request, axis: .vertical)
                            .lineLimit(1...4).focused($typing)
                        Button { typing = false; thinking = true } label: {
                            if thinking { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        }.frame(width: 44, height: 44).accessibilityLabel("Suggest edits")
                            .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.padding(.horizontal, 14).padding(.vertical, 5).background(Color.surface, in: .rect(cornerRadius: 18))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach([StudioAction.tight, .captions, .tall, .duck, .quiet, .loose, .noCaptions], id: \.rawValue) { item in
                                Button(item.rawValue) { add([item], text: item.rawValue) }.buttonStyle(.bordered)
                            }
                        }
                    }
                    Text("Review the changes before applying. You can undo the whole edit in one tap.").font(.footnote).foregroundStyle(Color.muted)
                }.padding(18).disabled(thinking)
            }
            .background(Color.paper)
            .safeAreaInset(edge: .bottom) {
                if !plan.isEmpty {
                    Button {
                        model.update { project in
                            for action in plan { action.apply(to: &project) }
                        }
                        dismiss()
                    } label: {
                        Text("Apply changes").font(.headline).foregroundStyle(Color.paper).frame(maxWidth: .infinity, minHeight: 34)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(thinking).padding(16).background(.ultraThinMaterial)
                }
            }
            .navigationTitle("AI edit").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .task(id: thinking) {
                guard thinking else { return }
                defer { thinking = false }
                do {
                    let edits = try await StudioAction.suggest(request)
                    try Task.checkCancellation()
                    if edits.isEmpty { message = "Try a change to captions, pacing, sound or framing." }
                    else { add(edits, text: request); request = "" }
                } catch { message = "On-device AI is unavailable. Choose an edit below." }
            }
        }
    }

    private func add(_ actions: [StudioAction], text: String) {
        message = ""
        if plan.isEmpty { history = [] }
        history = Array((history + [text]).suffix(2))
        plan = StudioAction.refine(plan, with: actions)
    }
}

struct MotionTools: View {
    let model: EditorModel
    @State private var running = false
    @State private var status = ""

    var body: some View {
        ToolSheet(title: "Framing & transitions", message: status) {
            Section {
                Button(running ? "Cancel tracking" : "Follow the main face in portrait") { running.toggle() }
                if running { ProgressView() }
                if model.project.finish.followFace == true {
                    Button("Stop following") { model.update { $0.finish.followFace = false } }.disabled(running)
                }
            } footer: { Text("Tracks the largest visible face. Best for one person.") }
            Section {
                Picker("Between clips", selection: Binding(get: { model.project.finish.cutEffect ?? CutEffect.none },
                    set: { value in model.update { $0.finish.cutEffect = value } })) {
                    ForEach(CutEffect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if let effect = model.project.finish.cutEffect, effect != .none {
                    let duration = model.project.finish.effectDuration ?? 0.45
                    Dial(title: "Duration", value: duration, range: 0.15...1,
                         shown: String(format: "%.2fs", duration)) { value in
                        model.update("duration") { $0.finish.effectDuration = value }
                    }
                }
            } footer: { Text("Effects appear when the source clip changes. Edits within a take stay clean.") }
            if model.canUndo { Button("Undo last edit") { model.undo() }.disabled(running) }
        }
        .task(id: running) {
            guard running else { return }
            defer { running = false }
            let clips = model.project.clips
            var tracked = clips
            do {
                for (index, clip) in clips.enumerated() {
                    status = "Finding faces · \(index + 1) of \(clips.count)"
                    if clip.focusPath?.isEmpty != false {
                        tracked[index].focusPath = try await FocusPoint.track(url: model.file(clip.file), duration: clip.info.duration)
                    }
                }
                try Task.checkCancellation()
                guard model.project.clips == clips else { status = "The clips changed. Try again."; return }
                guard tracked.contains(where: { $0.focusPath?.isEmpty == false }) else {
                    status = "No face found. Framing is unchanged."
                    return
                }
                model.update {
                    $0.clips = tracked
                    $0.finish.followFace = true
                    $0.finish.shape = .tall
                    $0.finish.whole = false
                }
                status = "Portrait framing applied."
            } catch { status = Task.isCancelled ? "" : "Couldn’t track faces. Try a clearer clip." }
        }
    }
}
