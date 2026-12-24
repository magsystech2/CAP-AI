import KeelCore
import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @AppStorage("speechLanguage") private var language = "en-US"
    @State private var path: [UUID] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var filming = false
    @State private var choosingFile = false
    @State private var importing: Task<Void, Never>?
    @State private var problem: String?
    @State private var deleting: Project?
    @State private var filmed: (url: URL, script: String)?
    @State private var search = ""
    @State private var chosen: Set<UUID> = []
    @State private var editing = EditMode.inactive
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deletingMany = false

    var body: some View {
        // The notice takes its own room, so it never covers the buttons of the screen below it.
        VStack(spacing: 0) {
            if !library.unsaved.isEmpty { notice("Your latest changes aren't saved. Free up space, then try again before you close CapAI.", "Try again") { library.retrySaves() } }
            else if let text = library.storageNotice { notice(text, "Dismiss") { library.storageNotice = nil } }
            screen
        }
        .background(Color.paper)
    }

    private func notice(_ text: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
            Button(title, action: act).fontWeight(.medium).foregroundStyle(Color.brass).frame(minHeight: 44)
        }
        .font(.subheadline).foregroundStyle(Color.ink)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.brassSoft, ignoresSafeAreaEdges: .top)
    }

    private var screen: some View {
        NavigationStack(path: $path) {
            Group {
                if library.projects.isEmpty && library.queue.isEmpty { empty } else { list }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle("CapAI")
            .toolbar {
                if !library.projects.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(editing.isEditing ? "Done" : "Select") { withAnimation { editing = editing.isEditing ? .inactive : .active }; chosen = [] }
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Picker("Speech for new imports", selection: $language) {
                            ForEach(["en-US", "en-GB", "en-IN", "es-ES", "fr-FR", "de-DE", "it-IT", "pt-BR", "hi-IN", "ta-IN", "ja-JP", "zh-CN", "ko-KR"], id: \.self) { code in
                                Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
                            }
                        }
                        Text("Unavailable on-device languages fall back to pause editing.")
                    } label: { Label("Speech language", systemImage: "globe") }
                    Button("Choose from Files", systemImage: "folder") { choosingFile = true }.disabled(library.isWorking)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if editing.isEditing { manyButtons.padding(.horizontal, 20).padding(.bottom, 8) }
                else if !(library.projects.isEmpty && library.queue.isEmpty) { buttons.padding(.horizontal, 20).padding(.bottom, 8) }
            }
            .navigationDestination(for: UUID.self) { id in
                if let project = library.projects.first(where: { $0.id == id }) {
                    EditorView(project: project, library: library).id(id)
                }
            }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            let loads = items.map(PickedVideo.load)
            if loads.count == 1 { start(loads[0]) } else { library.enqueue(loads) }
        }
        .fullScreenCover(isPresented: $filming, onDismiss: { if let filmed { self.filmed = nil; start(brief: filmed.script) { filmed.url } } }) {
            CameraView { filmed = ($0, $1) }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.movie]) { result in
            guard case .success(let url) = result else { return }
            start { try await Task.detached { try copyIn(url, to: .temporaryDirectory) }.value }
        }
        .fullScreenCover(isPresented: .constant(importing != nil)) {
            WorkingView(stage: library.stage ?? .copying, problem: problem) { importing?.cancel(); importing = nil; problem = nil }
        }
        .fullScreenCover(isPresented: .constant(library.saving != nil)) { SavingView() }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { project in
            TextField("Name", text: $newName)
            Button("Save") { library.rename(project, newName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(chosen.count) cuts?", isPresented: $deletingMany, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                library.projects.filter { chosen.contains($0.id) }.forEach(library.delete)
                (chosen, editing) = ([], .inactive)
            }
        } message: { Text("CapAI's copies and your edits are removed. The originals in Photos stay.") }
        .confirmationDialog("Delete this cut?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { project in
            Button("Delete", role: .destructive) { library.delete(project); deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { _ in Text("CapAI's copy and your edits are removed. The original in Photos stays.") }
    }

    private func start(brief: String = "", _ load: @escaping Library.Load) {
        importing = Task {
            do {
                let project = try await library.add(load, brief: brief)
                importing = nil
                path = [project.id]
            } catch {
                guard !Task.isCancelled else { return }
                problem = Library.explain(error)
            }
        }
    }

    private var pickButton: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .videos, preferredItemEncoding: .current) {
            Label("Import", systemImage: "plus").font(.headline).lineLimit(1).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(library.isWorking)
    }

    private var buttons: some View {
        ViewThatFits {
            HStack(spacing: 10) { filmButton; pickButton }
            VStack(spacing: 10) { filmButton; pickButton }
        }
    }

    private var filmButton: some View {
        Button { filming = true } label: {
            Label("Film a take", systemImage: "video").font(.headline).lineLimit(1).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered).controlSize(.large).disabled(library.isWorking)
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Film it messy.\nKeep the good take.")
                    .font(.largeTitle.weight(.semibold)).fontDesign(.serif)
                Text("Film or pick a video of someone talking. You can pick up to 10 at once. CapAI takes out the pauses, the ums and the false starts. Tap any crossed-out word to put it back.")
                    .foregroundStyle(Color.muted)
                buttons
                Label("Your video stays on this iPhone.", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Color.muted)
            }
            .foregroundStyle(Color.ink)
            .padding(24)
            .padding(.top, 24)
        }
    }

    private var list: some View {
        List(selection: editing.isEditing ? $chosen : nil) {
            if !library.queue.isEmpty {
                Section {
                    ForEach(library.queue) { job in jobRow(job) }
                } footer: {
                    if library.isWorking { Text("Keep CapAI open while it works through these.") }
                }
                .listRowBackground(Color.surface)
            }
            Section {
            ForEach(found) { project in
                NavigationLink(value: project.id) { row(project) }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { newName = project.title; renaming = project }
                        Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(project) }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = project }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash") { deleting = project }.tint(.red)
                    }
            }
            .listRowBackground(Color.surface)
            } footer: { if search.isEmpty, !library.projects.isEmpty { Text(total) } }
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, $editing)
        .searchable(text: $search, prompt: "Name or words you said")
        .overlay { if !search.isEmpty, found.isEmpty { ContentUnavailableView.search(text: search) } }
    }

    private var found: [Project] {
        guard !search.isEmpty else { return library.projects }
        return library.projects.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.take.line($0.edits).localizedCaseInsensitiveContains(search) }
    }

    private var total: String {
        let saved = library.projects.reduce(0) { $0 + max(0, $1.original.length - $1.plan.length * $1.finish.speed) }
        return "\(library.projects.count) \(library.projects.count == 1 ? "cut" : "cuts"), \(clock(saved)) taken out so far."
    }

    private var manyButtons: some View {
        HStack(spacing: 10) {
            Button { library.exportAll(library.projects.map(\.id).filter(chosen.contains)); (chosen, editing) = ([], .inactive) } label: {
                Label("Export \(chosen.count)", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            Button("Delete", systemImage: "trash", role: .destructive) { deletingMany = true }
                .labelStyle(.iconOnly).buttonStyle(.bordered)
        }
        .controlSize(.large)
        .disabled(chosen.isEmpty)
    }

    private func jobRow(_ job: Library.Job) -> some View {
        HStack(spacing: 14) {
            if let problem = job.problem {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.brass).accessibilityHidden(true)
                Text(problem).font(.subheadline)
                Spacer(minLength: 0)
                Button("Dismiss", systemImage: "xmark") { library.dismiss(job) }.labelStyle(.iconOnly).frame(width: 44, height: 44)
            } else if library.currentJob == job.id {
                ProgressView()
                Text(library.stage?.title ?? "Starting").font(.subheadline)
                Spacer(minLength: 0)
                Button("Stop all") { library.stopQueue() }.font(.subheadline).frame(minHeight: 44)
            } else {
                Image(systemName: "clock").foregroundStyle(Color.muted).accessibilityHidden(true)
                Text("Waiting").font(.subheadline).foregroundStyle(Color.muted)
            }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color.ink)
    }

    private func row(_ project: Project) -> some View {
        HStack(spacing: 14) {
            Group {
                if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() }
                else { Color.hairline }
            }
            .frame(width: 48, height: 64)
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.title).font(.headline).lineLimit(2).foregroundStyle(Color.ink)
                if project.exported != nil { Text("\(Image(systemName: "checkmark.circle")) Exported").font(.caption).foregroundStyle(Color.brass) }
                Text(cutLine(project.original.length, project.plan.length))
                    .font(.subheadline).foregroundStyle(Color.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct WorkingView: View {
    let stage: Library.Stage
    let problem: String?
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            if problem == nil { ProgressView().controlSize(.large).tint(.brass) }
            Text(problem == nil ? stage.title : "That video didn't open").font(.title2.weight(.semibold)).fontDesign(.serif).foregroundStyle(Color.ink)
            Text(problem ?? stage.detail).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            Spacer()
            Button(problem == nil ? "Cancel" : "Go back", action: cancel).buttonStyle(.bordered).controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.paper)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
