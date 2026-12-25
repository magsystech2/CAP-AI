import KeelCore
import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @State private var path: [UUID] = []
    @State private var intent = Intent.auto
    @State private var adding: Intent?
    /// Runs once the Add video sheet has gone, because two sheets can't trade places at once.
    @State private var afterAdding: (() -> Void)?
    /// Where the editor opens.
    @State private var opening: EditorStart?
    /// The tool the next video is for.
    @State private var pending: AppTool?
    @State private var showsTools = false
    @State private var showsKeys = false
    @FocusState private var finding: Bool
    @State private var choosing: AppTool?
    @State private var afterTools: (() -> Void)?
    @State private var prompting = false
    @State private var templates: TemplateChoice?
    @State private var sizes: [UUID: Int64] = [:]
    @AppStorage("projects.sort") private var sort = "newest"
    @AppStorage("projects.filter") private var filter = "all"
    @AppStorage("projects.grid") private var asGrid = true
    @State private var filming = false
    @State private var choosingFile = false
    @State private var importing: Task<Void, Never>?
    /// A filmed take left over from a stopped or failed import.
    @State private var waiting: Recording?
    @State private var problem: String?
    @State private var deleting: Project?
    @State private var afterFilming: (() -> Void)?
    @State private var search = ""
    @State private var chosen: Set<UUID> = []
    @State private var selecting = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Appearance.key) private var look = Appearance.light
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
    @State private var dropping = false
    private var arrivals: [URL] { OpenedFiles.shared.urls }

    var body: some View {
        // The notice takes its own room, so it never covers the buttons of the screen below it.
        VStack(spacing: 0) {
            if !library.unsaved.isEmpty { notice("Your latest changes aren't saved. Free up space, then try again before you close CapAI.", "Try again") { library.retrySaves() } }
            else if let text = library.storageNotice { notice(text, "Dismiss") { library.storageNotice = nil } }
            else if !path.isEmpty, let next = arrivals.first {
                notice(arrivals.count == 1 ? "“\(next.lastPathComponent)” is waiting. It opens when you leave this project." : "\(arrivals.count) videos are waiting. They open when you leave this project.", "Open now", close: { OpenedFiles.shared.urls = [] }) { path = [] }
            }
            else if path.isEmpty, let take = library.recordings.first { notice("A take you filmed isn't in a project yet. It's safe on this \(thisDevice).", "Choose") { waiting = take } }
            screen
        }
        .backdrop()
        .takesVideos($dropping, drop)
        // "Open With" in Finder, or videos dragged onto the Dock icon. They wait for whatever is under way.
        .task(id: Arrivals(count: arrivals.count, ready: canStart)) {
            guard canStart, !arrivals.isEmpty else { return }
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { openArrivals() }
        }
        .overlay {
            if dropping && canStart {
                RoundedRectangle(cornerRadius: 24).fill(Color.paper.opacity(0.8)).strokeBorder(Color.brass, lineWidth: 3)
                    .overlay { Label("Drop to auto cut", systemImage: "scissors").font(.display(.title2)).foregroundStyle(Color.ink) }
                    .padding(12).allowsHitTesting(false)
            }
        }
        .focusedSceneValue(\.home, canStart ? HomeActions(open: openFromFinder, film: { film() }, templates: { templates = TemplateChoice() }, tools: { showsTools = true }, show: { tab = $0 }, find: find, keys: { showsKeys = true }) : nil)
        .sheet(isPresented: $showsKeys) { ShortcutsSheet() }
    }

    private func find() {
        tab = .projects
        // Once the field is on the page.
        Task { try? await Task.sleep(for: .seconds(0.15)); finding = true }
    }

    /// Nothing else is open or being made.
    private var canStart: Bool { path.isEmpty && !library.isWorking && importing == nil && !filming && templates == nil && !showsTools && !showsKeys && adding == nil && introduced && !choosingFile && !arranging && !exportingBatch && choosing == nil && !selecting && waiting == nil && renaming == nil && moving == nil && deleting == nil && !deletingMany && library.saving == nil }

    private struct Arrivals: Equatable { let count: Int, ready: Bool }

    private func openArrivals() {
        let loads: [(String, Library.Load)] = arrivals.map { url in
            (url.lastPathComponent, { try await Task.detached { try copyIn(url, to: .temporaryDirectory) }.value })
        }
        OpenedFiles.shared.urls = []
        (intent, pending) = (onMac ? .manual : .auto, nil)
        if loads.count == 1 { start(loads[0].1) }
        else { tab = .batch; library.enqueue(loads, combine: false, manual: onMac, plain: onMac) }
    }

    /// One video opens in the editor. Several become a project each.
    private func drop(_ items: [PickedVideo]) -> Bool {
        guard canStart, let first = items.first else {
            items.forEach { try? FileManager.default.removeItem(at: $0.url) }
            return false
        }
        (intent, pending) = (.auto, nil)
        if items.count == 1 {
            let url = first.url
            start { url }
        } else {
            let jobs: [(String, Library.Load)] = items.map { item in
                let movie = QueuedMovie(owningTemporaryCopy: item.url)
                return (item.displayName, { try movie.makeAttempt() })
            }
            tab = .batch
            library.enqueue(jobs, combine: false)
        }
        return true
    }

    private func notice(_ text: String, _ title: String, close: (() -> Void)? = nil, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
            Button(title, action: act).fontWeight(.medium).foregroundStyle(Color.brass).frame(minHeight: 44)
            if let close { Button("Don't open", systemImage: "xmark", action: close).labelStyle(.iconOnly).foregroundStyle(Color.muted).frame(width: 44, height: 44) }
        }
        .font(.subheadline).foregroundStyle(Color.ink)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.brassSoft, ignoresSafeAreaEdges: .top)
    }

    @State private var sidebarVisible = true

    private var sidebarToggle: some View {
        Button {
            withAnimation(reduceMotion ? nil : .default) { sidebarVisible.toggle() }
        } label: {
            Image(systemName: "sidebar.left").frame(width: 36, height: 40).contentShape(.rect)
        }
        .buttonStyle(.plain).foregroundStyle(Color.ink)
        .accessibilityLabel(sidebarVisible ? "Hide sidebar" : "Show sidebar")
        .help(sidebarVisible ? "Hide sidebar" : "Show sidebar")
        .keyboardShortcut("s", modifiers: [.command, .control])
    }

    private var pages: some View {
        HStack(spacing: 0) {
            if onMac && sidebarVisible { desktopSidebar.sealed() }
            pageContent.sealed().environment(\.sharesBackdrop, onMac)
        }
    }

    private var pageContent: some View {
        NavigationStack(path: onMac ? .constant([]) : $path) {
            VStack(spacing: 0) {
                if onMac && tab != .home { macHeader.sealed() }
                switch tab {
                case .profile: PreferencesView(replay: { introduced = false })
                case .projects: projects.sealed()
                case .batch: batchTab.sealed()
                default: if onMac { desktopHome.sealed() } else { home.sealed() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .backdrop()
            .containerBackground(onMac ? AnyShapeStyle(.clear) : AnyShapeStyle(.background), for: .navigation)
            .navigationTitle(tab == .home ? "CapAI" : selecting ? "\(chosen.count) selected" : tab.rawValue)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbarVisibility(tab == .home || onMac ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if tab == .projects && !library.projects.isEmpty {
                    if !selecting { ToolbarItem(placement: .primaryAction) { arrangeMenu } }
                    ToolbarItem(placement: .primaryAction) {
                        Button(selecting ? "Done" : "Select") { withAnimation(reduceMotion ? nil : .default) { selecting.toggle() }; chosen = []; search = "" }
                    }
                }
            }
            .safeAreaBar(edge: .bottom) {
                if selecting { manyButtons.padding(.horizontal, 20).padding(.vertical, 10) }
                else if !onMac { WorkspaceBar(selection: $tab, busy: library.isWorking) { film() } }
            }
            .navigationDestination(for: UUID.self) { [opening] id in
                if let project = library.projects.first(where: { $0.id == id }) {
                    EditorView(project: project, library: library, start: opening).id(id)
                }
            }
        }
    }

    private var screen: some View {
        Group {
            // Its tools are pages with a stack of their own, and beside the video they can't sit inside this one.
            if onMac, let project = library.projects.first(where: { $0.id == path.last }) {
                EditorView(project: project, library: library, start: opening) { path = [] }.id(project.id)
            } else { pages.sealed() }
        }
        .sealed()
        .onChange(of: library.projects.map(\.id)) { _, ids in
            if ids.isEmpty { selecting = false; chosen = [] }
            if !folder.isEmpty && !folders.contains(folder) { folder = "" }
            let current = labels
            let kept = current.filter { ids.contains($0.key) }
            if kept.count != current.count, let data = try? JSONEncoder().encode(kept) { tags = data }
        }
        .onChange(of: tab) { _, _ in search = ""; folder = ""; chosen = []; if tab != .projects { selecting = false } }
        .onChange(of: path) { _, now in if now.isEmpty { opening = nil } }
        .task(id: library.projects.map(\.id)) { sizes = await library.sizes() }
        .sheet(isPresented: Binding(get: { !introduced }, set: { if !$0 { introduced = true } })) {
            IntroView { introduced = true }
            .sharing(library)
        }
        .sheet(isPresented: $exportingBatch) {
            BatchStudio(projects: library.projects.filter { chosen.contains($0.id) })
            .sharing(library)
        }
        .sheet(isPresented: $arranging) {
            ArrangeView(clips: $batch) { combine in
                library.enqueue(batch.map { ($0.name, PickedVideo.load($0.item)) }, combine: combine, manual: intent == .manual, plain: plain)
                arranging = false
            }
            .sharing(library)
        }
        .sealed()
        .alert("Move to folder", isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }), presenting: moving) { project in
            TextField("Folder name", text: $folderName)
            Button("Move") { assign(project, to: folderName) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Enter a new or existing name. Leave blank to remove the folder label.") }
        .sheet(isPresented: $showsTools, onDismiss: { afterTools?(); afterTools = nil }) {
            AllToolsSheet(preview: { template in
                afterTools = { templates = TemplateChoice(template: template) }
                showsTools = false
            }) { tool, project in afterTools = { use(tool, on: project) }; showsTools = false }
            .sharing(library)
        }
        .sheet(item: $choosing, onDismiss: { afterTools?(); afterTools = nil }) { tool in
            AllToolsSheet(tool: tool) { tool, project in afterTools = { use(tool, on: project) }; choosing = nil }
            .sharing(library)
        }
        .fullScreenCover(item: $templates, onDismiss: { afterTools?(); afterTools = nil }) { choice in
            TemplatesSheet(first: choice.template) { order in afterTools = { make(order) }; templates = nil }
            .sharing(library)
        }
        .sheet(item: $adding, onDismiss: { afterAdding?(); afterAdding = nil }) { [pending] kind in
            AddVideoSheet(intent: kind, tool: pending) { close(kind) { prompting = false; filming = true } } files: { close(kind) { choosingFile = true } } pick: { items in close(kind) { take(items) } }
            .sharing(library, compact: true)
        }
        .fullScreenCover(isPresented: $filming, onDismiss: { library.findRecordings(); afterFilming?(); afterFilming = nil }) { [prompting, intent, pending] in // captured, or the cover opens with the old value
            CameraView(prompting: prompting, photoLimit: intent.photoLimit(for: pending), recording: library.shelf.start()) { take in
                afterFilming = { finish(take) }
            } files: { afterFilming = { choosingFile = true } } photos: { items in afterFilming = { take(items) } }
            .sharing(library)
        }
        .sealed()
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.movie]) { result in
            guard case .success(let url) = result else { return }
            start { try await Task.detached { try copyIn(url, to: .temporaryDirectory) }.value }
        }
        .fullScreenCover(isPresented: .constant(importing != nil)) {
            WorkingView(stage: library.stage ?? .copying, problem: problem) { importing?.cancel(); importing = nil; problem = nil }
            .sharing(library)
        }
        .fullScreenCover(isPresented: .constant(library.saving != nil)) {
            SavingView()
            .sharing(library)
        }
        .confirmationDialog("The take you filmed", isPresented: Binding(get: { waiting != nil }, set: { if !$0 { waiting = nil } }), titleVisibility: .visible, presenting: waiting) { take in
            Button("Make a project") { (intent, pending) = (.auto, nil); finish(take) }
            Button("Save to Photos") { Task { await library.saveToPhotos(take) } }
            Button("Delete the take", role: .destructive) { library.remove(take) }
        } message: { take in Text("Filmed \(take.created.formatted(date: .abbreviated, time: .shortened)). Deleting it can't be undone.") }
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

    private func add(_ kind: Intent, for tool: AppTool? = nil) { (pending, adding) = (tool, kind) }

    /// Manual edit itself, not a tool like Captions that also keeps the whole video.
    private var plain: Bool { intent == .manual && pending == nil }

    private func film(script: Bool = false) { (intent, pending, prompting) = (.auto, nil, script); filming = true }

    /// Starts a tool, on a project or on a new video.
    private func use(_ tool: AppTool, on project: Project?) {
        if let project { opening = tool.start; path = [project.id]; return }
        switch tool {
        case .teleprompter: film(script: true)
        case .camera: film()
        case .templates: templates = TemplateChoice()
        case .auto: add(.auto)
        case .manual: add(.manual)
        case .describe: add(.describe)
        case .bulk: tab = .batch
        default: add(tool.intent, for: tool)
        }
    }

    private func close(_ kind: Intent, then next: @escaping () -> Void) {
        intent = kind
        afterAdding = next
        adding = nil
    }

    private func take(_ items: [PhotosPickerItem]) {
        guard let first = items.first else { return }
        if items.count == 1 { start(PickedVideo.load(first)) }
        else {
            batch = items.enumerated().map { ImportClip(name: "Clip \($0.offset + 1)", item: $0.element) }
            arranging = true
        }
    }

    /// Imports copies. The take itself stays until a saved project has it.
    private func finish(_ take: Recording) {
        let films = take.urls
        guard let first = films.first else { return }
        start(brief: take.brief, joining: films.dropFirst().map { film in { try Recording.copy(film) } }, filmed: take) { try Recording.copy(first) }
    }

    private func start(brief: String = "", joining: [Library.Load] = [], filmed: Recording? = nil, _ load: @escaping Library.Load) {
        importing = Task {
            do {
                let project = try await library.add(load, brief: brief, joining: joining, manual: intent == .manual, plain: plain)
                if let filmed, !library.unsaved.contains(project.id) { library.remove(filmed) }
                importing = nil
                opening = pending?.start ?? (intent == .describe ? .describe : nil)
                pending = nil
                path = [project.id]
            } catch {
                guard !Task.isCancelled else { return }
                let why = filmed != nil && !(error is MediaError) ? "CapAI couldn't make a project from this take." : Library.explain(error)
                problem = why + (filmed == nil ? "" : " What you filmed is still here. You'll find it on Home.")
            }
        }
    }

    private func make(_ order: TemplateOrder) {
        importing = Task {
            do {
                let project = try await library.make(order)
                (importing, opening, pending) = (nil, .play, nil)
                path = [project.id]
            } catch {
                guard !Task.isCancelled else { return }
                problem = Library.explain(error)
            }
        }
    }

    // MARK: Home

    // Keep the project window outside the navigation stack used by the tool panels.
    @ViewBuilder private func projectLink<LabelContent: View>(_ project: Project, @ViewBuilder label: () -> LabelContent) -> some View {
        if onMac {
            Button { opening = nil; path = [project.id] } label: { label() }
        } else {
            NavigationLink(value: project.id) { label() }
        }
    }

    private func openFromFinder() {
        (intent, pending) = (.manual, nil)
        choosingFile = true
    }

    private var desktopSidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                WaveMark(height: 22, rests: true)
                Text("CapAI").font(.title.bold())
            }
            .padding(.horizontal, 12).padding(.vertical, 24)
            sidebarRow("Home", "house", .home) { tab = .home }.help("⌘1")
            sidebarRow("Projects", "folder", .projects) { tab = .projects }.help("⌘2")
            sidebarRow("TrendFrame", "square.grid.2x2") { templates = TemplateChoice() }.help("⌘T")
                .disabled(!canStart)
            sidebarRow("Multi", "square.stack", .batch) { tab = .batch }.help("⌘3")
            Divider().padding(.vertical, 10)
            sidebarRow("Record", "video") { film() }.help("⌘R").disabled(!canStart)
            sidebarRow("All tools", "slider.horizontal.3") { showsTools = true }.help("⌘K").disabled(!canStart)
            Spacer(minLength: 12)
            sidebarRow("Settings", "gearshape", .profile) { tab = .profile }.help("⌘,")
        }
        .foregroundStyle(Color.ink).padding(12).frame(width: 210)
        .controlSurface(.regular.tint(Color.glaze), in: .rect(cornerRadius: 24))
        .padding(14)
    }

    private func sidebarRow(_ title: String, _ icon: String, _ destination: Workspace? = nil,
                            action: @escaping () -> Void) -> some View {
        let active = destination == tab
        return Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22).accessibilityHidden(true)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .font(.body.weight(active ? .semibold : .medium))
            .foregroundStyle(active ? Color.brass : Color.ink)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(active ? Color.chosen : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var desktopHome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    sidebarToggle
                    Text("Home").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { look = scheme == .dark ? .light : .dark } label: {
                        Image(systemName: scheme == .dark ? "sun.max" : "moon")
                            .frame(width: 40, height: 40).gloss(false, in: .circle)
                    }
                    .buttonStyle(SinkButton()).accessibilityLabel("Switch appearance").help("Light or dark (⇧⌘L)")
                    Button(action: openFromFinder) {
                        Label("Import video", systemImage: "square.and.arrow.down")
                            .font(.headline).foregroundStyle(Color.onIvory)
                            .padding(.horizontal, 20).frame(height: 44).polished(.ivory, in: .capsule)
                    }
                    .buttonStyle(.plain).disabled(!canStart).help("Open in Manual edit (⌘I)")
                }
                .padding(.horizontal, 20)
                HStack(spacing: 18) {
                    autoCard
                    VStack(spacing: 14) {
                        desktopChoice(.manual, "slider.horizontal.3", "Trim and arrange clips")
                        desktopChoice(.describe, "sparkles", "Ask CapAI")
                    }
                    .frame(maxWidth: 320)
                }
                .padding(.horizontal, 20)
                if !library.queue.isEmpty { jobs.padding(.horizontal, 20) }
                if !library.projects.isEmpty {
                    VStack(spacing: 8) {
                        heading("Recent projects", "See all projects") { tab = .projects }
                        HStack(spacing: 16) {
                            ForEach(library.projects.prefix(2)) { project in
                                recentCover(project)
                            }
                        }.padding(.horizontal, 20)
                    }
                }
                templateRow
            }
            .foregroundStyle(Color.ink).padding(.vertical, 24).padding(.trailing, 12)
            .frame(maxWidth: 1180).frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectHidden(true, for: .top) // it drew a strip beside the sidebar
    }

    private func desktopChoice(_ kind: Intent, _ icon: String, _ detail: String) -> some View {
        Button { add(kind) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(kind == .manual ? Color.ink : Color.brass)
                    .frame(width: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind == .manual ? "Manual edit" : "Describe").font(.title3.bold())
                    Text(detail).font(.subheadline).foregroundStyle(Color.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").foregroundStyle(Color.muted).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading).padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 104).gloss(false, in: .rect(cornerRadius: 22)).contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(SinkButton())
        .disabled(!canStart)
    }

    private func recentCover(_ project: Project) -> some View {
        Button { opening = nil; path = [project.id] } label: {
            Color.ink.frame(height: onMac ? 180 : 150)
                .overlay {
                    if let image = UIImage(contentsOfFile: library.poster(project).path) {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(project.title).font(onMac ? .title3.bold() : .headline).lineLimit(1).minimumScaleFactor(0.8)
                        Text("\(project.created.formatted(.relative(presentation: .named)))  ·  \(clock(project.plan.length))")
                            .font((onMac ? Font.subheadline : .footnote).monospacedDigit())
                    }
                    .foregroundStyle(.white).padding(onMac ? 18 : 14)
                }
                .framed()
        }
        .buttonStyle(.plain).contextMenu { actions(project) }
        .accessibilityLabel("Open \(project.title)")
        .overlay(alignment: .topTrailing) {
            Menu { actions(project) } label: {
                Image(systemName: "ellipsis").foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(.black.opacity(0.6), in: .circle)
            }
            .flatMenu().padding(10).accessibilityLabel("Options for \(project.title)")
        }
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(spacing: 16) {
                    top.sealed()
                    autoCard.sealed()
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        choice(.manual, "slider.horizontal.3", "Manual edit", Color.ink)
                        choice(.describe, "sparkles", "Describe", Color.brass)
                    }
                }
                .padding(.horizontal, 20)
                if !library.queue.isEmpty { jobs.padding(.horizontal, 20) }
                if !library.projects.isEmpty {
                    VStack(spacing: 8) {
                        heading("Recent", "See all projects") { tab = .projects }
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) { ForEach(library.projects.prefix(6)) { recentCover($0).frame(width: textSize.isAccessibilitySize ? 300 : 210) } }.scrollTargetLayout()
                        }
                        .contentMargins(.horizontal, 20, for: .scrollContent).scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
                    }
                }
                templateRow.sealed()
                Label(savedTime >= 1 ? "\(clock(savedTime)) cut so far. Your videos stay on this \(thisDevice)." : "Your videos stay on this \(thisDevice).", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 20)
            }
            .padding(.top, onMac ? 12 : 4).padding(.bottom, 24)
            .readable(1040)
        }
        .scrollIndicators(.hidden)
    }

    private var top: some View {
        HStack(spacing: 10) {
            WaveMark(height: 26, rests: true).fixedSize()
            Text("CapAI").font(.title2.bold()).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Group {
                HStack(spacing: 8) {
                    Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { look = scheme == .dark ? .light : .dark } } label: {
                        Image(systemName: scheme == .dark ? "sun.max" : "moon").font(.body.weight(.medium)).contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44).gloss(false, in: .circle).contentShape(.circle)
                    }
                    .accessibilityLabel(scheme == .dark ? "Use the light look" : "Use the dark look")
                    Button { showsTools = true } label: {
                        Label("All tools", systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold)).fixedSize()
                            .padding(.horizontal, 14).frame(height: 44).gloss(false, in: .capsule).contentShape(.capsule)
                    }
                }
            }
            .buttonStyle(SinkButton()).foregroundStyle(Color.ink)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge).padding(.bottom, 4)
    }

    /// The first thing to do here, so it is the only strong color on the page.
    private var autoCard: some View {
        Button { add(.auto) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "scissors").font(.title2.weight(.medium)).padding(.bottom, 8).accessibilityHidden(true)
                    Text("Auto cut").font(.largeTitle.bold())
                    Text(onMac ? "Remove pauses, filler words and retakes. Drop a video here to start." : "Remove pauses, filler words and retakes.").font(.subheadline).foregroundStyle(.white.opacity(0.9)).frame(maxWidth: onMac || textSize.isAccessibilitySize ? .infinity : 210, alignment: .leading)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.title3.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(Color(red: 0.10, green: 0.11, blue: 0.16)).frame(width: 48, height: 48).gloss(false, in: .circle).environment(\.colorScheme, .light).accessibilityHidden(true)
            }
            .foregroundStyle(.white).padding(20).frame(maxWidth: .infinity, minHeight: onMac ? 222 : 156)
            .background { DuskFace() }.contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(SinkButton()).disabled(library.isWorking).opacity(library.isWorking ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    private func choice(_ kind: Intent, _ symbol: String, _ title: String, _ tint: Color) -> some View {
        Button { add(kind) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(tint).accessibilityHidden(true)
                Text(title).font(.headline).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 68)
            .gloss(false, in: .rect(cornerRadius: 24)).contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(SinkButton()).disabled(library.isWorking).opacity(library.isWorking ? 0.6 : 1)
        .accessibilityElement(children: .combine).accessibilityHint(kind.detail)
    }

    private var templateRow: some View {
        let wide: CGFloat = textSize.isAccessibilitySize ? 210 : 148
        return VStack(alignment: .leading, spacing: 12) {
            heading("TrendFrame", "See all TrendFrame templates") { templates = TemplateChoice() }
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Template.allCases) { template in
                        Button { templates = TemplateChoice(template: template) } label: {
                            Color.surface.frame(width: wide, height: wide * 1.6)
                                .overlay { if let image = TemplatePreview.picture(template) { Image(uiImage: image).resizable().scaledToFill() } }
                                .overlay(alignment: .bottomLeading) { shade(template.title) }
                                .framed()
                        }
                        .accessibilityLabel(template.title)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent).scrollTargetBehavior(.viewAligned)
            .buttonStyle(.plain).scrollIndicators(.hidden)
            .disabled(library.isWorking).opacity(library.isWorking ? 0.6 : 1)
        }
    }

    private func heading(_ title: String, _ label: String, _ all: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.display(.title3)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: all) { Text("See all").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass).frame(minHeight: 44).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityLabel(label)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20)
    }

    /// A name on the foot of a picture.
    private func shade(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
            .padding(12).padding(.top, 40).frame(maxWidth: .infinity, alignment: .leading)
            .background { LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom) }
    }

    // MARK: Batch

    private var batchTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                wide("Cut several videos", "Pick up to 10. CapAI cuts them one after another.", "bulk-cut.jpg") { add(.auto) }
                    .disabled(library.isWorking)
                wide("Export several cuts", "Choose cuts to save or resize together.", "bulk-export.jpg") { tab = .projects; selecting = true }
                    .disabled(library.projects.isEmpty)
                jobs
            }
            .padding(20).readable(760)
        }
    }

    private func wide(_ title: String, _ detail: String, _ picture: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.display(.title3)).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.body.weight(.bold)).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(Color.onIvory)
                    .frame(width: 44, height: 44).background(Color.ivory, in: .circle).accessibilityHidden(true)
            }
            .foregroundStyle(.white).padding(18).frame(maxWidth: .infinity, minHeight: 216, alignment: .bottomLeading)
            .background {
                Color.surface.overlay { if let image = UIImage(named: picture) { Image(uiImage: image).resizable().scaledToFill() } }
                    .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .init(x: 0.5, y: 0.15), endPoint: .bottom) }
                    .overlay { Color.black.opacity(textSize.isAccessibilitySize ? 0.55 : 0) }
                    .accessibilityHidden(true)
            }
            .framed(24)
            .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }

    // MARK: Projects

    private var projects: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !selecting && !library.projects.isEmpty { searchField }
                if !folders.isEmpty && search.isEmpty { folderChips }
                jobs
                if asGrid { grid(found) } else { LazyVStack(spacing: 12) { ForEach(found) { entry($0) } } }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .readable(1040)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if library.projects.isEmpty && library.queue.isEmpty {
                ContentUnavailableView {
                    Label("No projects yet", systemImage: "rectangle.stack")
                } description: { Text("Film or import a video and it appears here.") } actions: {
                    Button("Start one") { tab = .home }.plainButton()
                }
            } else if !search.isEmpty, found.isEmpty { ContentUnavailableView.search(text: search) }
            else if found.isEmpty, filter != "all" {
                ContentUnavailableView { Label("Nothing here", systemImage: "line.3.horizontal.decrease") } actions: { Button("Show all") { filter = "all" }.plainButton() }
            }
        }
    }

    /// In the page, because the system places its own search field over the projects at the bottom.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
            TextField("Search", text: $search, prompt: Text("Name or words you said").foregroundStyle(Color.muted))
                .foregroundStyle(Color.ink).submitLabel(.search).autocorrectionDisabled().focused($finding)
            if !search.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly).foregroundStyle(Color.muted).frame(width: 44, height: 44)
            }
        }
        .padding(.leading, 14).padding(.trailing, search.isEmpty ? 14 : 0).frame(minHeight: 44)
        .background(Color.frost, in: .capsule).overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 0.75) }
    }

    /// The page's name and buttons, which an iPhone keeps in its navigation bar.
    private var macHeader: some View {
        HStack(spacing: 12) {
            sidebarToggle
            Text(selecting ? "\(chosen.count) selected" : tab == .profile ? "Settings" : tab.rawValue).font(.largeTitle.bold()).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            if tab == .projects && !library.projects.isEmpty {
                if !selecting { arrangeMenu.flatMenu().labelStyle(.iconOnly).frame(width: 40, height: 40).gloss(false, in: .circle).help("Sort, filter and view") }
                Button(selecting ? "Done" : "Select") { selecting.toggle(); chosen = []; search = "" }.plainButton()
            }
        }
        .padding(.horizontal, 20).padding(.top, 12).frame(maxWidth: tab == .batch || tab == .profile ? 760 : 1040).frame(maxWidth: .infinity)
    }

    private var arrangeMenu: some View {
        Menu {
            Picker("Sort by", systemImage: "arrow.up.arrow.down", selection: $sort) {
                Text("Newest").tag("newest"); Text("Name").tag("name"); Text("Longest").tag("longest"); Text("Largest").tag("largest")
            }.pickerStyle(.menu)
            Picker("Filter", systemImage: "line.3.horizontal.decrease", selection: $filter) {
                Text("All").tag("all"); Text("Exported").tag("exported"); Text("Not exported").tag("waiting")
            }.pickerStyle(.menu)
            Picker("View", systemImage: "square.grid.2x2", selection: $asGrid) { Text("List").tag(false); Text("Large pictures").tag(true) }.pickerStyle(.menu)
        } label: { Label("Sort, filter and view", systemImage: "line.3.horizontal.decrease") }
    }

    /// One project as a row: picture, name, date, length and size.
    @ViewBuilder private func entry(_ project: Project) -> some View {
        let on = chosen.contains(project.id)
        HStack(spacing: 0) {
            if selecting && tab == .projects {
                Button { if on { chosen.remove(project.id) } else { chosen.insert(project.id) } } label: {
                    HStack(spacing: 4) {
                        entryLabel(project)
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(on ? Color.brass : Color.muted).padding(.trailing, 16).accessibilityHidden(true)
                    }.contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            } else {
                projectLink(project) { entryLabel(project) }.buttonStyle(.plain)
                Menu { actions(project) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(Color.ink).frame(width: 48, height: 60).contentShape(.rect)
                }
                .flatMenu()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityLabel("Options for \(project.title)")
            }
        }
        .card()
        .overlay { if selecting && on { RoundedRectangle(cornerRadius: 24).strokeBorder(Color.brass, lineWidth: 2) } }
    }

    private func entryLabel(_ project: Project) -> some View {
        HStack(spacing: 14) {
            Color.hairline.frame(width: 66, height: 84)
                .overlay { if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() } }
                .clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading).foregroundStyle(Color.ink)
                Text(project.created.formatted(.relative(presentation: .named))).font(.footnote).foregroundStyle(Color.muted)
                HStack(spacing: 10) {
                    Text(cutLine(project))
                    if project.exported != nil { Text("Exported").fontWeight(.semibold).foregroundStyle(Color.brass) }
                    else if let size = sizes[project.id], !textSize.isAccessibilitySize { Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
                }
                .font(.footnote.monospacedDigit()).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(10).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var folderChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach([""] + folders, id: \.self) { name in
                    Button { folder = name } label: {
                        Text(name.isEmpty ? "All" : name).font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(minHeight: 44)
                            .foregroundStyle(folder == name ? Color.onIvory : Color.ink)
                            .background(folder == name ? Color.ivory : Color.frost, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(folder == name ? .isSelected : [])
                }
            }
        }
    }

    private func grid(_ list: [Project]) -> some View {
        let columns = textSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: onMac ? 212 : 150), spacing: 14, alignment: .top)]
        return LazyVGrid(columns: columns, spacing: 20) {
            ForEach(list) { project in
                if selecting {
                    let on = chosen.contains(project.id)
                    Button { if on { chosen.remove(project.id) } else { chosen.insert(project.id) } } label: { card(project, picked: on) }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                } else {
                    projectLink(project) { card(project, picked: nil) }
                        .buttonStyle(.plain)
                        .contextMenu { actions(project) }
                        .overlay(alignment: .topTrailing) {
                            Menu { actions(project) } label: {
                                Image(systemName: "ellipsis").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                                    .frame(width: 30, height: 30).background(.black.opacity(0.6), in: .circle)
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .flatMenu()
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
            Color.surface.aspectRatio(onMac ? 1.6 : 0.8, contentMode: .fit)
                .overlay {
                    if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() }
                    else { Image(systemName: "film").font(.title).foregroundStyle(Color.muted) }
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 4) {
                        if project.exported != nil { Text("Exported").fontWeight(.semibold).foregroundStyle(Color.brass) }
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
                .framed()
                .overlay { if picked == true { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.brass, lineWidth: 3) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading).foregroundStyle(Color.ink)
                Text(cutLine(project)).font(.footnote).foregroundStyle(Color.muted)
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
            .padding(16).card(18)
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
        var all = library.projects.filter { (!active || map[$0.id] == folder) && (filter == "all" || ($0.exported != nil) == (filter == "exported")) }
        switch sort {
        case "name": all.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "longest": all = all.map { ($0, $0.plan.length) }.sorted { $0.1 > $1.1 }.map(\.0)
        case "largest": all.sort { sizes[$0.id, default: 0] > sizes[$1.id, default: 0] }
        default: break
        }
        guard !search.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.take.line($0.edits).localizedCaseInsensitiveContains(search) }
    }

    private var savedTime: Double {
        library.projects.filter { $0.template == nil }.reduce(0) { $0 + max(0, $1.original.length - $1.plan.length * $1.finish.speed) }
    }

    private var manyButtons: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Multi export", systemImage: "rectangle.split.3x1") { exportingBatch = true }
                Button { library.exportAll(library.projects.map(\.id).filter(chosen.contains)); (chosen, selecting) = ([], false) } label: {
                    Label("Save whole cuts to Photos", systemImage: "photo")
                }
            } label: {
                Label("Export \(chosen.count)", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 34).foregroundStyle(chosen.isEmpty ? Color.muted : Color.white)
            }
            .mainButton()
            Button("Delete", systemImage: "trash", role: .destructive) { deletingMany = true }
                .labelStyle(.iconOnly).plainButton()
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

/// Nothing was cut to make a template, so it only says how long it is.
func cutLine(_ project: Project) -> String {
    project.template == nil ? cutLine(project.original.length, project.plan.length) : "\(clock(project.plan.length)), template"
}

/// The polished face of the first button on Home.
private struct DuskFace: View {
    @Environment(\.sunk) private var sunk
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28)
        shape.fill(LinearGradient.dusk)
            .shadow(color: Color(red: 0.30, green: 0.10, blue: 0.14).opacity(0.24), radius: sunk ? 4 : 12, y: sunk ? 2 : 5)
            .overlay { Sheen(0.24, in: shape) }
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.60), .white.opacity(0.08), .white.opacity(0.30)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1) }
    }
}

extension View {
    /// A picture with the soft corners and thin lit edge all of them share.
    func framed(_ radius: Double = 20) -> some View {
        clipShape(.rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.hairline, lineWidth: 0.75) }
            .contentShape(.rect(cornerRadius: radius))
    }
}

struct WorkingView: View {
    let stage: Library.Stage
    let problem: String?
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            if problem == nil { WaveMark(height: 90, loops: true).padding(.bottom, 12) }
            Text(problem == nil ? stage.title : "That didn't open").font(.display(.title2)).foregroundStyle(Color.ink)
            Text(problem ?? stage.detail).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            Spacer()
            Button(problem == nil ? "Cancel" : "Go back", action: cancel).plainButton()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .backdrop()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
