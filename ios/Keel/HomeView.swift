import KeelCore
import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @AppStorage("speechLanguage") private var language = "en-US"
    @State private var launch: EditorView.Tool?
    @State private var choosing: EditorView.Tool?
    @State private var pendingProject: UUID?
    @State private var single: PhotosPickerItem?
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

    @State private var tab = Workspace.home
    @State private var batch: [ImportClip] = []
    @State private var exportingBatch = false
    @State private var arranging = false
    @AppStorage("intro.seen") private var introduced = false
    @AppStorage("folders.v1") private var tags = Data()
    @State private var folder = ""
    @State private var moving: Project?
    @State private var folderName = ""

    var body: some View {
        // The notice takes its own room, so it never covers the buttons of the screen below it.
        VStack(spacing: 0) {
            if !library.unsaved.isEmpty { notice("Your latest changes aren't saved. Free up space, then try again before you close CapAI.", "Try again") { library.retrySaves() } }
            else if let text = library.storageNotice { notice(text, "Dismiss") { library.storageNotice = nil } }
            screen
            if path.isEmpty && !editing.isEditing {
                WorkspaceBar(selection: $tab, busy: library.isWorking) { filming = true }
            }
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
                if tab == .home { dashboard }
                else if tab == .profile {
                    PreferencesView(replay: { introduced = false })
                } else if library.projects.isEmpty && library.queue.isEmpty { empty } else { list }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle(tab == .home ? "CapAI" : tab.rawValue)
            .navigationBarTitleDisplayMode(tab == .home ? .inline : .large)
            .toolbar {
                if !library.projects.isEmpty && tab == .projects {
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
                else if tab != .home && tab != .profile && !(library.projects.isEmpty && library.queue.isEmpty) { buttons.padding(.horizontal, 20).padding(.bottom, 8) }
            }
            .navigationDestination(for: UUID.self) { id in
                if let project = library.projects.first(where: { $0.id == id }) {
                    EditorView(project: project, library: library, initial: launch ?? (tab == .studio ? .studio : nil)).id(id)
                }
            }
        }
        .onChange(of: path) { _, ids in if ids.isEmpty { launch = nil } }
        .sheet(item: $choosing, onDismiss: {
            if let item = single {
                single = nil
                start(PickedVideo.load(item))
            } else if let destination = pendingProject {
                pendingProject = nil
                path = [destination]
            }
        }) { choice in
            NavigationStack {
                List {
                    PhotosPicker(selection: $single, matching: .videos, preferredItemEncoding: .current) {
                        Label("Choose a new video", systemImage: "plus.circle.fill")
                    }.disabled(library.isWorking)
                    if !library.projects.isEmpty {
                        Section("Or use a project") {
                            ForEach(library.projects) { project in
                                Button { launch = choice; pendingProject = project.id; choosing = nil } label: { row(project) }
                            }
                        }
                    }
                }
                .onChange(of: single) { _, item in if item != nil { launch = choice; choosing = nil } }
                .navigationTitle(choice.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancel") { choosing = nil } }
            }.presentationDetents([.medium, .large])
        }
        .onChange(of: library.projects.map(\.id)) { _, ids in
            if ids.isEmpty { editing = .inactive; chosen = [] }
            if !folder.isEmpty && !folders.contains(folder) { folder = "" }
            let current = labels
            let kept = current.filter { ids.contains($0.key) }
            if kept.count != current.count, let data = try? JSONEncoder().encode(kept) { tags = data }
        }
        .onChange(of: tab) { _, _ in search = ""; folder = ""; chosen = [] }
        .sheet(isPresented: Binding(get: { !introduced }, set: { if !$0 { introduced = true } })) {
            IntroView { introduced = true }
        }
        .sheet(isPresented: $exportingBatch) {
            BatchStudio(projects: library.projects.filter { chosen.contains($0.id) })
        }
        .sheet(isPresented: $arranging) {
            ArrangeView(clips: $batch) { combine in
                library.enqueue(batch.map { ($0.name, PickedVideo.load($0.item)) }, combine: combine)
                arranging = false
            }
        }
        .alert("Move to folder", isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }), presenting: moving) { project in
            TextField("Folder name", text: $folderName)
            Button("Move") { assign(project, to: folderName) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Enter a new or existing name. Leave blank to remove the folder label.") }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            if items.count == 1 { start(PickedVideo.load(items[0])) }
            else {
                batch = items.enumerated().map { ImportClip(name: "Clip \($0.offset + 1)", item: $0.element) }
                arranging = true
            }
        }
        .fullScreenCover(isPresented: $filming, onDismiss: { if let filmed { self.filmed = nil; start(brief: filmed.script) { filmed.url } } }) {
            CameraView { filmed = ($0, $1) }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.movie]) { result in
            guard case .success(let url) = result else { return }
            start { try await Task.detached { try copyIn(url, to: .temporaryDirectory) }.value }
        }
        .fullScreenCover(isPresented: .constant(importing != nil)) {
            WorkingView(stage: library.stage ?? .copying, problem: problem) { importing?.cancel(); importing = nil; problem = nil; launch = nil }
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

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PhotosPicker(selection: $picked, maxSelectionCount: 10, selectionBehavior: .ordered,
                             matching: .videos, preferredItemEncoding: .current) { NewCutLabel() }
                    .buttonStyle(.plain).disabled(library.isWorking)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    StudioShortcut(title: "AI edit", icon: "sparkles", tint: .periwinkle) { choosing = .assist }
                    StudioShortcut(title: "Make Shorts", icon: "rectangle.portrait.on.rectangle.portrait", tint: .mint) { choosing = .shorts }
                    StudioShortcut(title: "Captions", icon: "captions.bubble", tint: .orange) { choosing = .captions }
                }
                if !library.queue.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(library.queue) { job in jobRow(job) }
                        if library.isWorking { Button("Stop all", role: .destructive) { library.stopQueue() } }
                    }.padding(16).background(Color.surface, in: .rect(cornerRadius: 18))
                }
                if library.projects.isEmpty {
                    Label("Your edits stay on this device. You can always go back to the original.", systemImage: "lock")
                        .font(.subheadline).foregroundStyle(Color.muted)
                } else {
                    HStack {
                        Text("Continue editing").font(.title3.bold())
                        Spacer()
                        Button("See all") { tab = .projects }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 14)], spacing: 20) {
                        ForEach(library.projects.prefix(6)) { project in
                            NavigationLink(value: project.id) {
                                PosterTile(project: project, url: library.poster(project))
                            }.buttonStyle(.plain)
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { newName = project.title; renaming = project }
                                Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(project) }
                                Button("Move to folder", systemImage: "folder") { folderName = labels[project.id] ?? ""; moving = project }
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = project }
                            }
                        }
                    }
                }
            }.padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: 840)
        }
    }

    private var pickButton: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current) {
            Label("Import", systemImage: "plus").font(.headline).lineLimit(1).foregroundStyle(Color.paper).frame(maxWidth: .infinity, minHeight: 34)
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
                Text(tab == .studio ? "Start with a recording" : "Your first cut")
                    .font(.largeTitle.weight(.semibold)) .fontDesign(.rounded)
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
            if !editing.isEditing && search.isEmpty {
                if tab == .studio {
                    Text("Choose a project to edit with AI, make Shorts or add layers.").listRowBackground(Color.brassSoft)
                } else {
                    Picker("Folder", selection: $folder) {
                        Text("All projects").tag("")
                        ForEach(folders, id: \.self) { Text($0).tag($0) }
                    }.listRowBackground(Color.surface)
                }
            }
            if !library.queue.isEmpty {
                Section {
                    ForEach(library.queue) { job in jobRow(job) }
                } footer: {
                    if library.isWorking {
                        Text("Keep CapAI open while processing.")
                        Button("Stop all", role: .destructive) { library.stopQueue() }
                    }
                }
                .listRowBackground(Color.surface)
            }
            Section {
            ForEach(found) { project in
                NavigationLink(value: project.id) { row(project) }
                    .contextMenu {
                        Button("Move to folder", systemImage: "folder") { folderName = labels[project.id] ?? ""; moving = project }
                        Button("Rename", systemImage: "pencil") { newName = project.title; renaming = project }
                        Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(project) }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = project }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash") { deleting = project }.tint(.red)
                    }
            }
            .listRowBackground(Color.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, $editing)
        .searchable(text: $search, prompt: "Name or words you said")
        .overlay { if !search.isEmpty, found.isEmpty { ContentUnavailableView.search(text: search) } }
    }

    private var labels: [UUID: String] {
        (try? JSONDecoder().decode([UUID: String].self, from: tags)) ?? [:]
    }

    private var folders: [String] {
        let map = labels
        return Set(library.projects.compactMap { map[$0.id] }).sorted()
    }

    private func assign(_ project: Project, to name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var map = labels
        map[project.id] = title.isEmpty ? nil : title
        if let data = try? JSONEncoder().encode(map) { tags = data }
        folder = ""
    }

    private var found: [Project] {
        let map = labels
        let active = !folder.isEmpty && folders.contains(folder)
        let all = library.projects.filter { !active || map[$0.id] == folder }
        guard !search.isEmpty else { return tab == .home ? Array(all.prefix(5)) : all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.take.line($0.edits).localizedCaseInsensitiveContains(search) }
    }

    private var manyButtons: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Smart Batch Studio", systemImage: "rectangle.split.3x1") { exportingBatch = true }
                Button { library.exportAll(library.projects.map(\.id).filter(chosen.contains)); (chosen, editing) = ([], .inactive) } label: {
                    Label("Save whole cuts to Photos", systemImage: "photo")
                }
            } label: {
                Label("Export \(chosen.count)", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 34).foregroundStyle(chosen.isEmpty ? Color.muted : Color.paper)
            }
            .buttonStyle(.borderedProminent)
            Button("Delete", systemImage: "trash", role: .destructive) { deletingMany = true }
                .labelStyle(.iconOnly).buttonStyle(.bordered)
        }
        .controlSize(.large)
        .disabled(chosen.isEmpty)
    }

    private func jobRow(_ job: Library.Job) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(job.name).bold()
                if let problem = job.problem {
                    Text(problem)
                } else if library.currentJob == job.id {
                    Text("Clip \(library.joiningIndex) of \(job.loads.count) · \(library.stage?.title ?? "Starting")")
                    if case .downloading(let value) = library.stage { ProgressView(value: value) }
                    else { ProgressView() }
                } else { Text("Waiting") }
            }.font(.subheadline)
            Spacer()
            if job.problem != nil { Button("Retry") { library.retry(job) } }
            Button("Remove", systemImage: "xmark") { library.dismiss(job) }.labelStyle(.iconOnly).frame(width: 44, height: 44)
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
            Text(problem == nil ? stage.title : "That video didn't open").font(.title2.weight(.semibold)) .fontDesign(.rounded).foregroundStyle(Color.ink)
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
