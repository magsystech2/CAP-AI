import KeelCore
import SwiftUI

/// Ask for an edit in your own words. Nothing changes until the person has seen it and says so.
struct AskSheet: View {
    let model: EditorModel
    /// Goes up each time someone asks for this page, also when it is already open.
    var called = 0
    /// Opens the page that can do what this one can't.
    var open: (EditorView.Tool) -> Void = { _ in }
    @State private var request = ""
    @State private var asking: Task<Void, Never>?
    @State private var answer: Assistant.Answer?
    /// The project and the words the answer is about.
    @State private var basis: Project?
    @State private var asked = ""
    @State private var off: Set<UUID> = []
    @State private var opened: Set<UUID> = []
    @State private var message = ""
    @State private var applied = false
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private static let examples = ["Start with the strongest line", "Make it 30 seconds", "Cut the last sentence", "Make it brighter", "Make it vertical with captions"]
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
                    } else if answer?.changes.isEmpty != false || request != asked {
                        // Once there are changes to look at, the one to press is under them.
                        Group { if answer?.changes.isEmpty == false { askButton.plainButton() } else { askButton.mainButton() } }.disabled(isEmpty).endsCard()
                    }
                }
                if let answer { results(answer) }
                if asking == nil, answer?.changes.isEmpty != false { suggestions }
            }
        } next: {
            // An iPhone shows this page at half height, where a list of changes would push this out of sight.
            if !onMac, !typing, answer?.changes.isEmpty == false {
                HStack(spacing: 12) {
                    Button { answer = nil } label: { Text("Discard").padding(.horizontal, 6) }.plainButton().fixedSize()
                    applyButton
                }
                .lineLimit(1).minimumScaleFactor(0.7).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .floatingBar()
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

    private var askButton: some View {
        Button { ask() } label: { Text("Show me the changes").frame(maxWidth: .infinity, minHeight: 32) }
    }

    /// The video with the chosen changes in it. Nothing when there are none, or when they would leave nothing to play.
    private var next: Project? { chosen.isEmpty ? nil : Assistant.apply(chosen, to: model.project) }

    private var applyButton: some View {
        Button { apply() } label: { Text(chosen.count == 1 ? "Apply this change" : "Apply \(chosen.count) changes").frame(maxWidth: .infinity, minHeight: 32) }
            .mainButton().disabled(next == nil)
    }

    @ViewBuilder private var suggestions: some View {
        if applied, model.canUndo { Section { Button("Undo", systemImage: "arrow.uturn.backward") { model.undo(); applied = false } } }
        Section {
            ForEach(Self.examples, id: \.self) { example in
                Button { request = example; ask() } label: { Label(example, systemImage: "sparkles").foregroundStyle(Color.ink) }
            }
        } header: { Text("Try").foregroundStyle(Color.muted) } footer: { Text("Read on this \(thisDevice) by Apple Intelligence. It can make mistakes, so you see every change first.").foregroundStyle(Color.muted) }
    }

    @ViewBuilder private func results(_ answer: Assistant.Answer) -> some View {
        if !answer.changes.isEmpty {
            let next = next
            Section {
                ForEach(answer.changes) { change in row(change) }
                if onMac { applyButton.endsCard() }
            } header: { Text("Changes").foregroundStyle(Color.muted) } footer: {
                Group {
                    if let next {
                        let old = clock(model.cutLength), new = clock(next.plan.length)
                        Text(old == new ? "You can undo it." : "The video goes from \(old) to \(new). You can undo it.")
                    }
                    else if !chosen.isEmpty { Text("Together these would leave nothing to play. Turn one off.") }
                }
                .foregroundStyle(Color.muted)
            }
            if onMac { Button(role: .cancel) { self.answer = nil } label: { Text("Discard").frame(maxWidth: .infinity, minHeight: 36) } }
        }
        if !answer.notes.isEmpty {
            Section {
                ForEach(answer.notes, id: \.self) { Label($0, systemImage: "info.circle").foregroundStyle(Color.ink) }
                ForEach(answer.places.compactMap { EditorView.Tool(rawValue: $0.rawValue) }) { tool in
                    Button { open(tool) } label: { Label("Open \(tool.title)", systemImage: tool.icon) }
                }
            } header: { Text("Good to know").foregroundStyle(Color.muted) }
        }
    }

    private func row(_ change: Assistant.Change) -> some View {
        let all = opened.contains(change.id), lines = all ? change.lines : Array(change.lines.prefix(3)), more = change.lines.count - lines.count
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { !off.contains(change.id) }, set: { on in if on { off.remove(change.id) } else { off.insert(change.id) } })) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.title).font(.callout.weight(.semibold)).foregroundStyle(Color.ink)
                        if !change.detail.isEmpty { Text(change.detail).font(.subheadline).foregroundStyle(Color.muted) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: symbol(change.kind)).font(.callout.weight(.semibold)).foregroundStyle(Color.ink) }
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
        case .set(let setting):
            switch setting {
            case .brightness, .contrast, .color, .colorsAsFilmed: "sun.max"
            case .warmth: "thermometer.medium"
            case .speed: "gauge.with.dots.needle.67percent"
            case .zoom, .strongZoom: "plus.magnifyingglass"
            case .mirror: "arrow.left.and.right"
            case .shape, .whole: "aspectratio"
            case .grain, .glow, .backgroundAsFilmed: "slider.horizontal.3"
            case .captionSize, .captionPlace, .captionColor, .captionFont, .captionStyle, .capitals: "captions.bubble"
            case .music, .noMusic: "music.note"
            }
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
                if model.project == project { basis = project; asked = request; answer = found } else { message = "The video changed, so ask again." }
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

private extension View {
    /// The button a card ends with, as far from its edges on every side.
    func endsCard() -> some View { listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 12, trailing: 12)).listRowSeparator(.hidden) }
}
