import KeelCore
import SwiftUI

/// Ask for an edit in your own words. Nothing changes until the person has seen it and says so.
struct AskSheet: View {
    let model: EditorModel
    /// Goes up each time someone asks for this page, also when it is already open.
    var called = 0
    @State private var request = ""
    @State private var asking: Task<Void, Never>?
    @State private var answer: Assistant.Answer?
    /// The project the answer is about.
    @State private var basis: Project?
    @State private var off: Set<UUID> = []
    @State private var opened: Set<UUID> = []
    @State private var message = ""
    @State private var applied = false
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private static let examples = ["Start with the strongest line", "Make it 30 seconds", "Cut the last sentence", "Make it vertical with captions"]
    private var chosen: [Assistant.Change] { (answer?.changes ?? []).filter { !off.contains($0.id) } }
    private var isEmpty: Bool { request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ToolSheet(title: "Ask LineCut", message: message) {
            if model.project.deferredSpeech == true { Section { ReadWords(model: model) } }
            if let problem = Assistant.problem {
                Section { Label(problem, systemImage: "sparkles").foregroundStyle(Color.ink) } footer: { Text("Creator studio still has quick edits to choose from.").foregroundStyle(Color.muted) }
            } else {
                Section {
                    TextField("What should change?", text: $request, prompt: textSize.hint("What should change?", "Your change"), axis: .vertical)
                        .lineLimit(1...5).focused($typing).submitLabel(.go)
                        .asksOnReturn($request) { ask() }
                    if asking != nil {
                        let big = textSize.isAccessibilitySize
                        (big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                            HStack(spacing: 10) { ProgressView(); Text("Reading your video…").foregroundStyle(Color.muted) }
                            if !big { Spacer(minLength: 8) }
                            Button { stop() } label: { Text("Stop").frame(minWidth: 44, minHeight: 44).contentShape(.rect) }.fixedSize()
                        }
                        .frame(minHeight: 44)
                    } else {
                        Button { ask() } label: { Text("Show me the changes").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 44) }.dims().disabled(isEmpty)
                    }
                } footer: { Group { if answer == nil { Text("Read on this \(thisDevice) by Apple Intelligence. It can make mistakes, so you see every change first.") } }.foregroundStyle(Color.muted) }
                if let answer { results(answer) } else if asking == nil { suggestions }
            }
        }
        .onAppear { model.pause(); model.showsCut = true }
        // On a Mac the bar beside the words looks like a field, so the next letters have to land in this one. On an iPhone the keyboard would hide the examples.
        .task(id: called) {
            guard onMac, Assistant.problem == nil else { return }
            try? await Task.sleep(for: .seconds(0.15))
            if !Task.isCancelled { typing = true }
        }
        .onDisappear { asking?.cancel() }
        .onChange(of: model.project) { _, now in
            if answer != nil, now != basis { answer = nil; message = "The video changed, so ask again." }
        }
        .task(id: message) {
            guard !message.isEmpty else { return }
            AccessibilityNotification.Announcement(message).post()
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { message = "" }
        }
    }

    @ViewBuilder private var suggestions: some View {
        if applied, model.canUndo { Section { Button("Undo", systemImage: "arrow.uturn.backward") { model.undo(); applied = false } } }
        Section {
            ForEach(Self.examples, id: \.self) { example in
                Button { request = example; ask() } label: { Label(example, systemImage: "sparkles").foregroundStyle(Color.ink) }
            }
        } header: { Text("Try").foregroundStyle(Color.muted) }
    }

    @ViewBuilder private func results(_ answer: Assistant.Answer) -> some View {
        if !answer.changes.isEmpty {
            let next = chosen.isEmpty ? nil : Assistant.apply(chosen, to: model.project)
            Section {
                ForEach(answer.changes) { change in row(change) }
                Button { apply() } label: {
                    Text(chosen.count == 1 ? "Apply this change" : "Apply \(chosen.count) changes").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 44)
                }
                .dims().disabled(next == nil)
                Button(role: .cancel) { self.answer = nil } label: { Text("Discard").frame(maxWidth: .infinity, minHeight: 36) }
            } header: { Text("Changes").foregroundStyle(Color.muted) } footer: {
                Group {
                    if let next { Text("The video goes from \(clock(model.cutLength)) to \(clock(next.plan.length)). You can undo it.") }
                    else if !chosen.isEmpty { Text("Together these would leave nothing to play. Turn one off.") }
                }
                .foregroundStyle(Color.muted)
            }
        }
        if !answer.notes.isEmpty {
            Section { ForEach(answer.notes, id: \.self) { Label($0, systemImage: "info.circle").foregroundStyle(Color.ink) } } header: { Text("Good to know").foregroundStyle(Color.muted) }
        }
    }

    private func row(_ change: Assistant.Change) -> some View {
        let all = opened.contains(change.id), lines = all ? change.lines : Array(change.lines.prefix(3)), more = change.lines.count - lines.count
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { !off.contains(change.id) }, set: { on in if on { off.remove(change.id) } else { off.insert(change.id) } })) {
                Label(change.title, systemImage: symbol(change.kind)).font(.callout.weight(.semibold)).foregroundStyle(Color.ink)
            }
            ForEach(lines.indices, id: \.self) { index in
                Text(lines[index].text).font(.subheadline).foregroundStyle(Color.muted).strikethrough(change.kind == .cut && !lines[index].text.hasPrefix("…"))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if more > 0 { Button("Show \(more) more") { opened.insert(change.id) }.font(.subheadline.weight(.medium)).buttonStyle(.borderless) }
        }
        .padding(.vertical, 4)
    }

    private func symbol(_ kind: Assistant.Change.Kind) -> String {
        switch kind {
        case .cut: "scissors"; case .back: "arrow.uturn.backward"; case .first: "arrow.up.to.line"; case .last: "arrow.down.to.line"; case .look: "wand.and.stars"
        }
    }

    private func ask() {
        guard !isEmpty, asking == nil else { return }
        let project = model.project, request = request
        typing = false; answer = nil; message = ""; applied = false; off = []; opened = []
        asking = Task {
            // Once Return is done with the field, so the keyboard doesn’t cover the answer.
            try? await Task.sleep(for: .milliseconds(80))
            typing = false
            do {
                let found = try await Assistant.answer(request, for: project)
                guard !Task.isCancelled else { return }
                if model.project == project { basis = project; answer = found } else { message = "The video changed, so ask again." }
                AccessibilityNotification.Announcement(found.changes.isEmpty ? found.notes.joined(separator: " ") : "\(found.changes.count) changes to look at").post()
            } catch {
                if !Task.isCancelled { message = Assistant.explain(error) }
            }
            if !Task.isCancelled { asking = nil }
        }
    }

    private func stop() { asking?.cancel(); asking = nil }

    private func apply() {
        guard let next = Assistant.apply(chosen, to: model.project) else { return }
        let count = chosen.count
        answer = nil; request = ""
        model.update(by: .person) { $0 = next }
        applied = true
        message = count == 1 ? "Done. Play it, or undo." : "\(count) changes made. Play it, or undo."
    }
}
