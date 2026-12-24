import KeelCore
import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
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
    @State private var selecting = false
    @Environment(\.dynamicTypeSize) private var textSize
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
            if path.isEmpty && !selecting {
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
                switch tab {
                case .profile: PreferencesView(replay: { introduced = false })
                case .projects: projects
                default: home
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle(tab == .home ? "CapAI" : selecting ? "\(chosen.count) selected" : tab.rawValue)
            .toolbar {
                if tab == .projects && !library.projects.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button(selecting ? "Done" : "Select") { withAnimation { selecting.toggle() }; chosen = []; search = "" }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting { manyButtons.padding(.horizontal, 20).padding(.bottom, 8) }
            }
            .navigationDestination(for: UUID.self) { id in
                if let project = library.projects.first(where: { $0.id == id }) {
                    EditorView(project: project, library: library).id(id)
                }
            }
        }
        .onChange(of: library.projects.map(\.id)) { _, ids in
            if ids.isEmpty { selecting = false; chosen = [] }
            if !folder.isEmpty && !folders.contains(folder) { folder = "" }
            let current = labels
            let kept = current.filter { ids.contains($0.key) }
            if kept.count != current.count, let data = try? JSONEncoder().encode(kept) { tags = data }
        }
        .onChange(of: tab) { _, _ in search = ""; folder = ""; chosen = []; selecting = false }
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
                (chosen, selecting) = ([], false)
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

    // MARK: Home

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if library.projects.isEmpty && library.queue.isEmpty {
                    Text("Film or pick a video of someone talking. CapAI takes out the pauses, the ums and the false starts. Tap any crossed-out word to put it back.")
                        .foregroundStyle(Color.muted)
                }
                starts
                jobs
                if !library.projects.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Recent").font(.title3.weight(.semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button("See all") { tab = .projects }.frame(minHeight: 44)
                        }
                        grid(Array(library.projects.prefix(4)))
                    }
                    Text(total).font(.footnote.monospacedDigit()).foregroundStyle(Color.muted)
                }
                Label("Your videos stay on this iPhone.", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
    }

    /// The ways to begin a cut, in the page itself so nothing floats over the projects.
    private var starts: some View {
        VStack(spacing: 12) {
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button { filming = true } label: { tile("Film a take", "With a teleprompter", "video.fill", filled: true) }
                PhotosPicker(selection: $picked, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current) {
                    tile("Import", "Up to 10 videos", "photo.on.rectangle", filled: false)
                }
            }
            Button { choosingFile = true } label: {
                Label("Choose from Files", systemImage: "folder").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.surface, in: .rect(cornerRadius: 14))
            }
            .foregroundStyle(Color.ink)
        }
        .buttonStyle(.plain)
        .disabled(library.isWorking)
        .opacity(library.isWorking ? 0.5 : 1)
    }

    private func tile(_ title: String, _ detail: String, _ symbol: String, filled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.title2).foregroundStyle(filled ? Color.paper : Color.brass).accessibilityHidden(true)
            Spacer(minLength: 16)
            Text(title).font(.headline)
            Text(detail).font(.footnote).opacity(0.8)
        }
        .foregroundStyle(filled ? Color.paper : Color.ink)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .leading)
        .background(filled ? Color.brass : Color.surface, in: .rect(cornerRadius: 20))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    // MARK: Projects

    private var projects: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !selecting && !library.projects.isEmpty { searchField }
                if !folders.isEmpty && search.isEmpty { folderChips }
                jobs
                grid(found)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if library.projects.isEmpty && library.queue.isEmpty {
                ContentUnavailableView {
                    Label("No projects yet", systemImage: "rectangle.stack")
                } description: { Text("Film or import a video and it appears here.") } actions: {
                    Button("Start one") { tab = .home }.buttonStyle(.bordered).controlSize(.large)
                }
            } else if !search.isEmpty, found.isEmpty { ContentUnavailableView.search(text: search) }
        }
    }

    /// In the page, because the system places its own search field over the projects at the bottom.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
            TextField("Search", text: $search, prompt: Text("Name or words you said").foregroundStyle(Color.muted))
                .foregroundStyle(Color.ink).submitLabel(.search).autocorrectionDisabled()
            if !search.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly).foregroundStyle(Color.muted).frame(width: 44, height: 44)
            }
        }
        .padding(.leading, 14).padding(.trailing, search.isEmpty ? 14 : 0).frame(minHeight: 44)
        .background(Color.surface, in: .rect(cornerRadius: 14))
    }

    private var folderChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach([""] + folders, id: \.self) { name in
                    Button { folder = name } label: {
                        Text(name.isEmpty ? "All" : name).font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(minHeight: 44)
                            .foregroundStyle(folder == name ? Color.paper : Color.ink)
                            .background(folder == name ? Color.brass : Color.surface, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(folder == name ? .isSelected : [])
                }
            }
        }
    }

    private func grid(_ list: [Project]) -> some View {
        let columns = textSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]
        return LazyVGrid(columns: columns, spacing: 20) {
            ForEach(list) { project in
                if selecting {
                    let on = chosen.contains(project.id)
                    Button { if on { chosen.remove(project.id) } else { chosen.insert(project.id) } } label: { card(project, picked: on) }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                } else {
                    NavigationLink(value: project.id) { card(project, picked: nil) }
                        .buttonStyle(.plain)
                        .contextMenu { actions(project) }
                        .overlay(alignment: .topTrailing) {
                            Menu { actions(project) } label: {
                                Image(systemName: "ellipsis").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                                    .frame(width: 30, height: 30).background(.black.opacity(0.6), in: .circle)
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .accessibilityLabel("Options for \(project.title)")
                        }
                }
            }
        }
    }

    @ViewBuilder private func actions(_ project: Project) -> some View {
        Button("Rename", systemImage: "pencil") { newName = project.title; renaming = project }
        Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(project) }
        Button("Move to folder", systemImage: "folder") { folderName = labels[project.id] ?? ""; moving = project }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = project }
    }

    /// `picked` is nil outside selection.
    private func card(_ project: Project, picked: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.surface.aspectRatio(0.8, contentMode: .fit)
                .overlay {
                    if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() }
                    else { Image(systemName: "film").font(.title).foregroundStyle(Color.muted) }
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 4) {
                        if project.exported != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.brass).accessibilityLabel("Exported") }
                        Text(clock(project.plan.length)).monospacedDigit()
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.7), in: .capsule).padding(8)
                }
                .overlay(alignment: .topLeading) {
                    if let picked {
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(picked ? Color.brass : .white)
                            .background(.black.opacity(0.6), in: .circle).padding(10).accessibilityHidden(true)
                    }
                }
                .clipShape(.rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(picked == true ? Color.brass : Color.hairline, lineWidth: picked == true ? 3 : 1) }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading).foregroundStyle(Color.ink)
                Text(cutLine(project.original.length, project.plan.length)).font(.footnote).foregroundStyle(Color.muted)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var jobs: some View {
        if !library.queue.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(library.queue) { job in jobRow(job) }
                if library.isWorking {
                    HStack {
                        Text("Keep CapAI open while processing.").font(.footnote).foregroundStyle(Color.muted)
                        Spacer()
                        Button("Stop all", role: .destructive) { library.stopQueue() }.font(.footnote.weight(.medium)).frame(minHeight: 44)
                    }
                }
            }
            .padding(16).background(Color.surface, in: .rect(cornerRadius: 18))
        }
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
        guard !search.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.take.line($0.edits).localizedCaseInsensitiveContains(search) }
    }

    private var total: String {
        let saved = library.projects.reduce(0) { $0 + max(0, $1.original.length - $1.plan.length * $1.finish.speed) }
        return "\(library.projects.count) \(library.projects.count == 1 ? "cut" : "cuts"), \(clock(saved)) taken out so far."
    }

    private var manyButtons: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Smart Batch Studio", systemImage: "rectangle.split.3x1") { exportingBatch = true }
                Button { library.exportAll(library.projects.map(\.id).filter(chosen.contains)); (chosen, selecting) = ([], false) } label: {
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
