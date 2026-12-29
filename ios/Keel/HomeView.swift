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
    @State private var showsKeys = false
    @FocusState private var finding: Bool
    /// The tool that needs a video, while the person picks one.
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
    /// What was typed on Home, for the search in Projects. Going to another page clears the search.
    @State private var sought = ""
    @State private var chosen: Set<UUID> = []
    @State private var selecting = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deletingMany = false

    @State private var tab = Workspace.home
    @State private var maker = SurpriseMaker()
    @State private var surprising = false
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
            if !library.unsaved.isEmpty { notice("Your latest changes aren't saved. Free up space, then try again before you close LineCut.", "Try again") { library.retrySaves() } }
            else if let text = library.storageNotice { notice(text, "Dismiss") { library.storageNotice = nil } }
            else if !path.isEmpty, let next = arrivals.first {
                notice(arrivals.count == 1 ? "“\(next.lastPathComponent)” is waiting. It opens when you leave this project." : "\(arrivals.count) videos are waiting. They open when you leave this project.", "Open now", close: { OpenedFiles.shared.urls = [] }) { path = [] }
            }
            else if path.isEmpty, let take = library.recordings.first { notice("A take you filmed isn't in a project yet. It's safe on this \(thisDevice).", "Choose") { waiting = take } }
            screen
        }
        .backdrop()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in library.retrySaves() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in library.retrySaves() }
        .takesVideos($dropping, drop)
        .task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { maker.prepare() }
        }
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
        .focusedSceneValue(\.home, canStart ? HomeActions(open: openFromFinder, film: { film() }, findTitle: tab == .tools ? "Find a Tool" : "Find a Project", find: find, keys: { showsKeys = true },
                                                            add: { add($0) }, last: lastProject.map { id in { opening = nil; path = [id] } }, pick: library.projects.isEmpty ? nil : { tab = .projects; (selecting, chosen, search) = (true, [], "") }, layout: { tab = .projects; asGrid.toggle() }, sidebar: { withAnimation(reduceMotion ? nil : .default) { sidebarVisible.toggle() } }) : nil)
        .focusedSceneValue(\.picks, picks)
        .focusedSceneValue(\.go, canGo ? GoActions(show: { page in go(to: page) { if page == .tools { typeSoon() } } }, templates: library.isWorking ? nil : { if templates == nil, !library.isWorking { go { templates = TemplateChoice() } } }, add: library.isWorking ? nil : { kind in if adding != kind, !library.isWorking { go { add(kind) } } }) : nil)
        .keyHints(leading: path.isEmpty && sidebarVisible ? 240 : 0)
        .overlay { if onMac, let tool = choosing { videoWindow(tool).transition(.opacity) } else if onMac, let kind = adding { addWindow(kind).transition(.opacity) } }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: choosing != nil || adding != nil)
        .onChange(of: adding) { _, kind in if onMac && kind == nil { afterAdding?(); afterAdding = nil } }
        .onChange(of: choosing) { _, tool in if onMac && tool == nil { afterTools?(); afterTools = nil } }
        .sheet(isPresented: $showsKeys) { ShortcutsSheet() }
    }

    private var lastProject: UUID? { library.projects.max { library.edited($0) < library.edited($1) }?.id }

    /// What the keys do to the projects being chosen.
    private var picks: PickActions? {
        guard selecting, path.isEmpty, !exportingBatch, !deletingMany, deleting == nil, library.saving == nil else { return nil }
        let some = !chosen.isEmpty, shown = Set(found.map(\.id))
        return PickActions(all: { chosen = chosen == shown ? [] : shown }, export: some ? { exportingBatch = true } : nil, save: some ? saveChosen : nil,
                           delete: some ? deleteChosen : nil, done: { (selecting, chosen) = (false, []) })
    }
    /// One is asked about by name.
    private func deleteChosen() {
        if chosen.count == 1, let one = library.projects.first(where: { chosen.contains($0.id) }) { deleting = one } else { deletingMany = true }
    }
    private func saveChosen() { library.exportAll(library.projects.map(\.id).filter(chosen.contains)); (chosen, selecting) = ([], false) }

    private func find() {
        if tab != .tools { tab = .projects }
        typeSoon()
    }
    /// Puts the cursor in the search, once the field is on the page.
    private func typeSoon() { Task { try? await Task.sleep(for: .seconds(0.15)); finding = true } }

    /// Nothing else is open or being made.
    private var canStart: Bool { path.isEmpty && !library.isWorking && importing == nil && !filming && templates == nil && !showsKeys && adding == nil && introduced && !choosingFile && !arranging && !exportingBatch && choosing == nil && !selecting && waiting == nil && renaming == nil && moving == nil && deleting == nil && !deletingMany && library.saving == nil }

    /// Leaving loses nothing: no filming, no template being filled in, and no question waiting for an answer.
    private var canGo: Bool { onMac && !fillingTemplate && importing == nil && !filming && !showsKeys && introduced && !choosingFile && !arranging && !exportingBatch && waiting == nil && renaming == nil && moving == nil && deleting == nil && !deletingMany && library.saving == nil }

    /// Closes whatever lies over the pages, then does the next thing once it is gone.
    private func go(to page: Workspace? = nil, _ next: @escaping () -> Void) {
        // The page behind an open project changes only once the person agrees to leave it.
        library.leave {
            showsCredits = false
            (selecting, chosen) = (false, [])
            if let page { tab = page }
            close(then: next)
        }
    }
    private func close(then next: @escaping () -> Void) {
        if templates != nil { afterTools = next; templates = nil }
        else if choosing != nil { afterTools = next; choosing = nil }
        else if adding != nil { afterAdding = next; adding = nil }
        else if !path.isEmpty { path = []; Task { try? await Task.sleep(for: .seconds(0.6)); if path.isEmpty { next() } } }
        else { next() }
    }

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
        // Very large text gets the whole width, with the button below it. These words must never be cut off.
        (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))) {
            Text(text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                Button(action: act) { Text(title).fontWeight(.medium).foregroundStyle(Color.brass).frame(minHeight: 44).contentShape(.rect) }
                if let close { Button(action: close) { Label("Don't open", systemImage: "xmark").labelStyle(.iconOnly).foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(.rect) } }
            }
        }
        .font(.subheadline).dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(Color.ink)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.brassSoft, ignoresSafeAreaEdges: .top)
    }

    @State private var sidebarVisible = true
    @State private var showsCredits = false
    @State private var fillingTemplate = false
    /// Settings scrolls to what the videos take up, and lights it up.
    @State private var toStorage = false

    private var sidebarToggle: some View {
        Button {
            withAnimation(reduceMotion ? nil : .default) { sidebarVisible.toggle() }
        } label: {
            Image(systemName: "sidebar.left").frame(width: 36, height: 40).contentShape(.rect)
        }
        .quietButton().foregroundStyle(Color.ink)
        .accessibilityLabel(sidebarVisible ? "Hide sidebar" : "Show sidebar")
        .keyTag("⌃⌘S", .foot).help(sidebarVisible ? "Hide sidebar (⌃⌘S)" : "Show sidebar (⌃⌘S)")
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
                case .profile: PreferencesView(replay: { introduced = false }, credits: $showsCredits, toStorage: $toStorage)
                case .projects: projects.sealed()
                case .batch: batchTab.sealed()
                case .surprise: SurpriseView(maker: maker, finish: make).sealed()
                case .tools: AllToolsView(search: search, open: open, preview: { templates = TemplateChoice(template: $0) }) { if !onMac { searchField } }.sealed()
                default: if onMac { desktopHome.sealed() } else { home.sealed() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .backdrop()
            .containerBackground(onMac ? AnyShapeStyle(.clear) : AnyShapeStyle(.background), for: .navigation)
            .navigationTitle(tab == .home ? "LineCut" : selecting ? (chosen.isEmpty ? "Choose videos" : "\(chosen.count) chosen") : tab.rawValue)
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
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { manyButtons.floatingBar() }
                // Above the keyboard it would cover what a search found.
                else if !onMac, !finding { WorkspaceBar(selection: $tab, busy: library.isWorking) { film() } }
            }
            .navigationDestination(isPresented: $showsCredits) { AcknowledgementsView() }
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
            } else { pages.sealed().environment(\.keysAway, adding != nil || choosing != nil) }
        }
        .sealed()
        .onChange(of: library.wantsAnother) { _, wants in
            guard wants else { return }
            library.wantsAnother = false
            (path, tab) = ([], .home)
            // The editor has to be gone before Home can show anything.
            Task { try? await Task.sleep(for: .seconds(0.6)); if path.isEmpty { add(.auto) } }
        }
        .onChange(of: library.wantsReview) { _, id in
            guard let id else { return }
            library.wantsReview = nil
            // The page on top has to be gone before the editor can show.
            Task { try? await Task.sleep(for: .seconds(0.6)); if library.projects.contains(where: { $0.id == id }) { path = [id] } }
        }
        .onChange(of: library.projects.map(\.id)) { _, ids in
            if ids.isEmpty { selecting = false; chosen = [] }
            if !folder.isEmpty && !folders.contains(folder) { folder = "" }
            let current = labels
            let kept = current.filter { ids.contains($0.key) }
            if kept.count != current.count, let data = try? JSONEncoder().encode(kept) { tags = data }
        }
        .onChange(of: tab) { _, _ in (search, sought) = (sought, ""); folder = ""; chosen = []; if tab == .projects { library.newCuts = 0 } else { selecting = false } }
        // Coming back from a project shouldn’t bring the search keyboard up again.
        .onChange(of: path) { _, now in if now.isEmpty { opening = nil } else { finding = false } }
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
        .popup { $0.alert("Move to folder", isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }), presenting: moving) { project in
            TextField("Folder name", text: $folderName)
            Button("Move") { assign(project, to: folderName) }.keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Enter a new or existing name. Leave blank to remove the folder label.") } }
        .sheet(item: onMac ? .constant(nil) : $choosing, onDismiss: { afterTools?(); afterTools = nil }) { tool in
            ToolVideoSheet(tool: tool) { project in afterTools = { use(tool, on: project) }; choosing = nil }
            .sharing(library)
        }
        .fullScreenCover(item: $templates, onDismiss: { afterTools?(); afterTools = nil }) { choice in
            TemplatesSheet(first: choice.template, filling: $fillingTemplate, home: { go(to: .home) { } }) { order, save in afterTools = { make(order, save: save) }; templates = nil }
            .environment(\.popped, false).environment(\.around, scheme)
            .sharing(library)
        }
        .fullScreenCover(isPresented: $surprising, onDismiss: { afterTools?(); afterTools = nil }) {
            SurpriseView(maker: maker, close: { surprising = false }) { order, save in afterTools = { make(order, save: save) }; surprising = false }
            .environment(\.around, scheme)
            .sharing(library)
        }
        .sheet(item: onMac ? .constant(nil) : $adding, onDismiss: { afterAdding?(); afterAdding = nil }) { [pending] kind in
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
        .popup { $0.alert("The take you filmed", isPresented: Binding(get: { waiting != nil }, set: { if !$0 { waiting = nil } }), presenting: waiting) { take in
            Button("Make a project") { (intent, pending) = (.auto, nil); finish(take) }
            Button("Save to Photos") { Task { await library.saveToPhotos(take) } }
            Button("Delete the take", role: .destructive) { library.remove(take) }
            Button("Cancel", role: .cancel) {}
        } message: { take in Text("Filmed \(take.created.formatted(date: .abbreviated, time: .shortened)). Deleting it can't be undone.") } }
        .popup { $0.alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { project in
            TextField("Name", text: $newName)
            Button("Save") { library.rename(project, newName) }.keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } }
        .popup { $0.alert("Delete these cuts?", isPresented: $deletingMany, presenting: chosen.count) { count in
            Button("Delete \(count)", role: .destructive) {
                library.projects.filter { chosen.contains($0.id) }.forEach(library.delete)
                (chosen, selecting) = ([], false)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Your edits are removed too. Videos from Photos stay there, but ones filmed in LineCut may have no other copy.") } }
        .asksToDelete($deleting) { library.delete($0); (chosen, selecting) = ([], false) }
    }

    private func add(_ kind: Intent, for tool: AppTool? = nil) { (pending, adding) = (tool, kind) }

    /// Manual edit itself, not a tool like Captions that also keeps the whole video.
    private var plain: Bool { intent == .manual && pending == nil }

    private func film(script: Bool = false) { (intent, pending, prompting) = (.auto, nil, script); filming = true }

    /// From All tools. One that works on a video asks for which, unless there is none to choose from.
    private func open(_ tool: AppTool) { if tool.start != nil && !library.projects.isEmpty { choosing = tool } else { use(tool, on: nil) } }

    /// Return in the search of All tools opens what it found first.
    private func openFound() {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, canStart else { return }
        if let tool = AppTool.found(query).first { open(tool) } else if let template = Template.meant(by: query) { templates = TemplateChoice(template: template) }
    }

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
                let why = filmed != nil && !(error is MediaError) && !error.isOutOfSpace ? "LineCut couldn't make a project from this take." : Library.explain(error)
                problem = why + (filmed == nil ? "" : " What you filmed is still here. You'll find it on Home.")
            }
        }
    }

    private func make(_ order: TemplateOrder, save: Bool = false) {
        importing = Task {
            do {
                let project = try await library.make(order)
                (importing, opening, pending) = (nil, .play, nil)
                guard save else { path = [project.id]; return }
                // One full screen has to be gone before the next can show.
                try? await Task.sleep(for: .seconds(0.7))
                library.exportAll([project.id])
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

    /// A small page over the dimmed one. A click beside it closes it.
    private func popup(width: CGFloat, close: @escaping () -> Void, @ViewBuilder _ content: @escaping () -> some View) -> some View {
        GeometryReader { box in
            ZStack {
                Color(red: 0.11, green: 0.098, blue: 0.082).opacity(dark ? 0.6 : 0.35).contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
                content().environment(library)
                    .frame(maxWidth: width, maxHeight: box.size.height * 0.8).fixedSize(horizontal: false, vertical: true)
                    .background(Color.surface, in: .rect(cornerRadius: 16)).clipShape(.rect(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(0.14), radius: 24, y: 10).padding(24)
                    .accessibilityAddTraits(.isModal)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
    }

    private func videoWindow(_ tool: AppTool) -> some View {
        popup(width: 520) { choosing = nil } _: {
            ToolVideoSheet(tool: tool, close: { choosing = nil }) { project in afterTools = { use(tool, on: project) }; choosing = nil }
        }
    }

    private func addWindow(_ kind: Intent) -> some View {
        popup(width: 480) { adding = nil } _: {
            AddVideoSheet(intent: kind, tool: pending, film: { close(kind) { prompting = false; filming = true } }, files: { close(kind) { choosingFile = true } }, pick: { items in close(kind) { take(items) } }, close: { adding = nil })
        }
    }

    private var desktopSidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Wordmark(size: 22).padding(.horizontal, 12).padding(.top, 20).padding(.bottom, 24)
            sidebarRow("Home", "house", .home) { tab = .home }.keyTag("⌘1")
            sidebarRow("Projects", "folder", .projects) { tab = .projects }.keyTag("⌘2")
            sidebarRow("Templates", AppTool.templates.symbol) { templates = TemplateChoice() }.keyTag("⌘T")
                // Behind an open window no row can be pressed, so this one shouldn't be the only gray one.
                .disabled(!canStart && adding == nil && choosing == nil)
            sidebarRow("Multi", Workspace.batch.icon, .batch) { tab = .batch }.keyTag("⌘3")
            sidebarRow("All tools", Workspace.tools.icon, .tools) { tab = .tools }.keyTag("⌘K")
            sidebarRow("Surprise", "gift", .surprise) { tab = .surprise }.keyTag("⌘4")
            Spacer(minLength: 12)
            sidebarRow("Settings", "gearshape", .profile) { tab = .profile }.keyTag("⌘,")
            HStack {
                Text("Appearance").font(.system(size: 13)).foregroundStyle(Color.muted).lineLimit(1).keyTag("⌥⌘L", .above).accessibilityHidden(true)
                Spacer(minLength: 6)
                LookPicker()
            }
            .padding(.leading, 12).padding(.top, 8)
            if !sizes.isEmpty {
                Button { showsCredits = false; tab = .profile; toStorage = true } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Storage").font(.system(size: 14, weight: .medium))
                    Text("\(ByteCountFormatter.string(fromByteCount: sizes.values.reduce(0, +), countStyle: .file)) in \(library.projects.count) \(library.projects.count == 1 ? "project" : "projects")").font(.system(size: 13)).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                .padding(14).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }.contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.plain).hoverGlow(14).padding(.top, 10).help("See what each project takes up").accessibilityHint("Opens Settings at the storage list")
            }
        }
        .foregroundStyle(Color.ink).padding(.vertical, 16).padding(.horizontal, dark ? 16 : 12).frame(width: dark ? 240 : 232)
        .overlay(alignment: .trailing) { Rectangle().fill(Color.hairline).frame(width: 1).ignoresSafeArea() }
    }

    private func sidebarRow(_ title: String, _ icon: String, _ destination: Workspace? = nil,
                            action: @escaping () -> Void) -> some View {
        let active = destination == tab
        return Button { showsCredits = false; action() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16)).foregroundStyle(active ? Color.brass : Color.muted).frame(width: 22).accessibilityHidden(true)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .font(.system(size: dark ? 14 : 15, weight: active ? .medium : .regular)).foregroundStyle(Color.ink)
            .padding(.horizontal, 12).frame(height: 40)
            .background(active ? Color.chosen : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .quietButton(8).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var dark: Bool { scheme == .dark }

    /// Serif on paper, plain on charcoal.
    private func heading(_ size: Double, dark small: Double) -> Font { dark ? .system(size: small, weight: .medium) : .system(size: size, weight: .medium, design: .serif) }

    private var desktopHome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    if !sidebarVisible { sidebarToggle }
                    // Out of sight here, but its shortcut still works.
                    Greeting()
                        .background { if sidebarVisible { sidebarToggle.opacity(0).allowsHitTesting(false).accessibilityHidden(true) } }
                    Spacer()
                    if !dark && !library.projects.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
                            TextField("Search projects", text: $search, prompt: Text("Search projects").foregroundStyle(Color.muted)).autocorrectionDisabled().onSubmit { if !search.isEmpty { sought = search; tab = .projects } }
                        }
                        .font(.system(size: 14)).padding(.horizontal, 14).frame(height: 40).frame(maxWidth: 260)
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }.keyTag("⌘F")
                    }
                    Menu {
                        Button("From Finder…", systemImage: "folder") { openFromFinder() }
                        Button("From Photos…", systemImage: "photo.on.rectangle") { add(.manual) }
                        Button("Record…", systemImage: "record.circle") { film() }
                    } label: {
                        Label("Import video", systemImage: "square.and.arrow.down").font(.system(size: dark ? 14 : 15, weight: .medium)).foregroundStyle(dark ? Color.brass : Color.onWalnut)
                            .padding(.horizontal, dark ? 14 : 16).frame(height: dark ? 36 : 40)
                            .background { if !dark { Color.clear.solid(.rect(cornerRadius: 12)) } }
                            .overlay { if dark { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.brass, lineWidth: 1) } }.contentShape(.rect)
                    }
                    .flatMenu(dark ? 10 : nil).keyTag("⌘I", .corner).disabled(!canStart).help("Open a video in the editor")
                }
                if !dark, let latest = library.projects.first {
                    HStack(spacing: 20) { continueCard(latest).keyTag(latest.id == lastProject ? "⌘↩" : nil, .low); quickStart.frame(width: 300) }.frame(height: 312).padding(.top, 28)
                } else {
                    HStack(alignment: .top, spacing: dark ? 18 : 20) { autoCard.keyTag("⌘5", .top); manualCard.keyTag("⌘6", .top); trendCard.keyTag("⌘T", .top) }
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 28)
                }
                jobs.padding(.top, library.queue.isEmpty ? 0 : 24)
                let recent = library.projects.dropFirst(dark ? 0 : 1).prefix(dark ? 8 : 6)
                if !recent.isEmpty {
                    HStack {
                        Text("Recent projects").font(heading(22, dark: 20)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { tab = .projects } label: { Text("View all").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.brass).padding(.horizontal, 10).frame(minHeight: 34).contentShape(.rect) }
                            .quietButton().padding(.vertical, 3).padding(.trailing, -10).accessibilityLabel("View all projects")
                    }
                    .padding(.top, dark ? 28 : 32).padding(.bottom, 12)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: dark ? 16 : 20, alignment: .top), count: dark ? 4 : 3), spacing: dark ? 16 : 20) {
                        ForEach(recent) { recentCard($0) }
                    }
                }
            }
            .foregroundStyle(Color.ink).padding(dark ? 32 : 36)
            .frame(maxWidth: 1112).frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectHidden(true, for: .top) // it drew a strip beside the sidebar
    }

    /// The latest project, large, to carry on with.
    private func continueCard(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Continue working").font(.system(size: 18, weight: .medium)).accessibilityAddTraits(.isHeader)
            Button { opening = nil; path = [project.id] } label: {
                Color.stage.overlay { if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() } }
                    .overlay { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom) }
                    .overlay(alignment: .topLeading) { badge(project).padding(12) }
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(Color(red: 0.11, green: 0.098, blue: 0.082)).frame(width: 38, height: 38).background(Color(red: 0.97, green: 0.957, blue: 0.937), in: .circle).padding(12)
                    }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(project.title).font(.system(size: 18, weight: .medium)).lineLimit(1)
                            Text(when(project)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.88))
                        }
                        .foregroundStyle(.white).padding(16)
                    }
                    .clipShape(.rect(cornerRadius: 12)).litEdge(.rect(cornerRadius: 12)).contentShape(.rect(cornerRadius: 12))
            }
            .quietButton().accessibilityLabel("Continue \(project.title), \(clock(project.plan.length))").contextMenu { actions(project) }
        }
        .padding(18).frame(maxWidth: .infinity).modifier(HomeCard())
    }

    /// The three ways to begin.
    private var quickStart: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quick start").font(.system(size: 18, weight: .medium)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 12) {
                quick("Auto cut", AppTool.auto.symbol, "Pauses, ums and retakes out") { add(.auto) }.keyTag("⌘5", .corner)
                quick("Manual edit", AppTool.manual.symbol, "Cut by words or timeline") { add(.manual) }.keyTag("⌘6", .corner)
                quick("Templates", AppTool.templates.symbol, "For your photos and videos") { templates = TemplateChoice() }.keyTag("⌘T", .corner)
            }
        }
        .padding(18).frame(maxHeight: .infinity, alignment: .top).modifier(HomeCard())
    }

    private func quick(_ title: String, _ symbol: String, _ detail: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Color.brass).frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium))
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.brass).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).frame(maxHeight: .infinity).plate(Color.stage.opacity(0.8), 12, lit: .chosen).contentShape(.rect)
        }
        .quietButton().disabled(!canStart)
    }

    private func badge(_ project: Project) -> some View {
        Text(clock(project.plan.length)).font(.footnote.weight(.medium).monospacedDigit()).foregroundStyle(.white)
            .padding(.horizontal, 9).padding(.vertical, 4).background(.black.opacity(dark ? 0.6 : 0.72), in: .capsule)
    }

    private func when(_ project: Project, short: Bool = false) -> String {
        let edited = library.edited(project)
        let words = project.take.words.count { $0.kind == .word }
        let ago = Date.now.timeIntervalSince(edited) < 60 ? "just now" : edited.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))
        return (short && words > 0 ? ago : "Edited \(ago)") + (words == 0 ? "" : "  ·  \(words.formatted()) \(words == 1 ? "word" : "words")")
    }

    private var autoCard: some View { startCard("Auto cut", AppTool.auto.symbol, "Takes out silences, filler words and retakes for a first draft.", "Start auto cut") { add(.auto) } }
    private var manualCard: some View { startCard("Manual edit", AppTool.manual.symbol, "Cut by the words or on the timeline, with every tool at hand.", "Open editor") { add(.manual) } }
    private var trendCard: some View { startCard("Templates", AppTool.templates.symbol, "Turn your photos and videos into a styled, moving story.", "Choose a template") { templates = TemplateChoice() } }

    /// One way to begin. The whole card is the button.
    /// One that is off keeps its `detail` readable, since that says why.
    private func startCard(_ title: String, _ symbol: String, _ detail: String, _ action: String, off: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(dark ? Color.brass : Color.onWalnut)
                        .frame(width: 44, height: 44).background(dark ? .clear : Color.walnut, in: .circle)
                        .overlay { if dark { Circle().strokeBorder(Color.brass, lineWidth: 1) } }.accessibilityHidden(true)
                    Text(title).font(onMac ? heading(20, dark: 18) : dark ? .title3.weight(.medium) : .display(.title3)).padding(.top, 16)
                    if !dark { Capsule().fill(Color.accentSoft).frame(width: 40, height: 2).padding(.top, 6).accessibilityHidden(true) }
                }
                .opacity(off ? 0.4 : 1)
                Text(detail).font(onMac ? .system(size: 14) : .subheadline).lineSpacing(3).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true).padding(.top, dark ? 8 : 12)
                if dark {
                    Spacer(minLength: 16)
                    Text(action).font(onMac ? .system(size: 14, weight: .medium) : .subheadline.weight(.medium)).foregroundStyle(Color.onWalnut)
                        .frame(maxWidth: .infinity, minHeight: 36).solid(.rect(cornerRadius: 8)).opacity(off ? 0.4 : 1)
                }
            }
            .foregroundStyle(Color.ink).multilineTextAlignment(.leading)
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(HomeCard())
        }
        .buttonStyle(SinkButton()).disabled(!canStart || off).opacity(library.isWorking ? 0.6 : 1)
    }

    private struct HomeCard: ViewModifier {
        @Environment(\.colorScheme) private var scheme
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.lit) private var lit
        private var radius: Double { scheme == .dark ? 12 : 16 }
        func body(content: Content) -> some View {
            content.background { RoundedRectangle(cornerRadius: radius).fill(lit ? Color.warm : .surface).shadow(color: .black.opacity(scheme == .light ? 0.04 : 0), radius: 4, y: 2) }
                .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(contrast == .increased ? Color.muted : lit ? Color.accentSoft : Color.hairline, lineWidth: 1).allowsHitTesting(false) }
                .hasFace().contentShape(.rect)
        }
    }

    private func recentCard(_ project: Project) -> some View {
        Button { opening = nil; path = [project.id] } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.stage.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() } }
                    .overlay(alignment: .bottomTrailing) {
                        badge(project).padding(8)
                    }
                    .clipShape(.rect(topLeadingRadius: dark ? 8 : 12, topTrailingRadius: dark ? 8 : 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text(project.title).font(onMac ? heading(16, dark: 15) : dark ? .headline.weight(.medium) : .display(.headline)).fewLines(2).multilineTextAlignment(.leading)
                    // A narrow card has no room for "Edited" and the number of words on one line.
                    ViewThatFits(in: .horizontal) {
                        Text(when(project))
                        Text(when(project, short: !textSize.isAccessibilitySize))
                    }
                    .font(onMac ? .system(size: dark ? 12 : 13) : .footnote).foregroundStyle(Color.muted).fewLines(1).multilineTextAlignment(.leading)
                }
                // The cards beside each other are as tall as the tallest. Without this, a stack squeezes its words before it uses the room.
                .fixedSize(horizontal: false, vertical: true).padding(16).padding(.trailing, 28)
            }
            .foregroundStyle(Color.ink).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).modifier(HomeCard())
        }
        .quietButton().accessibilityLabel("Open \(project.title), \(clock(project.plan.length)), \(project.exported == nil ? "draft" : "exported")")
        .contextMenu { actions(project) }
        .overlay(alignment: .bottomTrailing) {
            Menu { actions(project) } label: {
                Image(systemName: "ellipsis").font(.body.weight(.medium)).foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(.rect)
            }
            .flatMenu().padding(.trailing, 4).padding(.bottom, 12).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityLabel("Options for \(project.title)")
        }
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(spacing: 16) {
                    top.sealed()
                    Greeting().frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
                    autoCard.sealed()
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        choice(.manual, AppTool.manual.symbol, "Manual edit", Color.gold)
                        choice(.describe, AppTool.describe.symbol, "Describe", Color.gold)
                    }
                }
                .padding(.horizontal, 20)
                surpriseCard.padding(.horizontal, 20)
                if !library.queue.isEmpty { jobs.padding(.horizontal, 20) }
                if !library.projects.isEmpty {
                    VStack(spacing: 8) {
                        heading("Recent", "See all projects") { tab = .projects }
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 12) { ForEach(library.projects.prefix(6)) { recentCard($0).frame(width: textSize.isAccessibilitySize ? 300 : 210) } }.fixedSize(horizontal: false, vertical: true).scrollTargetLayout()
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
            Wordmark(size: 24).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Group {
                HStack(spacing: 8) {
                    LookButton()
                    Button { tab = .tools } label: {
                        Label("All tools", systemImage: Workspace.tools.icon).font(.subheadline.weight(.semibold)).fixedSize()
                            .padding(.horizontal, 14).frame(height: 44).gloss(false, in: .capsule).contentShape(.capsule)
                    }
                }
            }
            .buttonStyle(SinkButton()).foregroundStyle(Color.ink)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge).padding(.bottom, 4)
    }

    private func choice(_ kind: Intent, _ symbol: String, _ title: String, _ tint: Color) -> some View {
        Button { add(kind) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(tint).accessibilityHidden(true)
                Text(title).font(.headline).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 68)
            .gloss(false, in: .rect(cornerRadius: 16)).contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(SinkButton()).disabled(library.isWorking).opacity(library.isWorking ? 0.6 : 1)
        .accessibilityHint(kind.detail)
    }

    private var surpriseCard: some View {
        Button { surprising = true } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Surprise", systemImage: "gift").font(.caption.weight(.semibold)).foregroundStyle(Color.brass)
                    Text("See a video made from your photos").font(.display(.headline)).foregroundStyle(Color.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) { Text("Surprise me"); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass)
                }
                Spacer(minLength: 0)
                if !textSize.isAccessibilitySize, let image = TemplatePreview.picture(.goldenHour) {
                    Color.clear.frame(width: 104, height: 104).overlay { Image(uiImage: image).resizable().scaledToFill() }.clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
                }
            }
            .padding(14).modifier(HomeCard()).contentShape(.rect)
        }
        .quietButton().disabled(!canStart)
    }

    private var templateRow: some View {
        let wide: CGFloat = textSize.isAccessibilitySize ? 210 : 148
        return VStack(alignment: .leading, spacing: 12) {
            heading("Templates", "See all templates") { templates = TemplateChoice() }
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
            .quietButton().scrollIndicators(.hidden)
            .disabled(library.isWorking).opacity(library.isWorking ? 0.6 : 1)
        }
    }

    private func heading(_ title: String, _ label: String, _ all: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.display(.title3)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: all) { Text("See all").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass).padding(.horizontal, onMac ? 10 : 0).frame(minHeight: 44).contentShape(.rect) }
                .quietButton().padding(.trailing, onMac ? -10 : 0).accessibilityLabel(label)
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
            VStack(alignment: .leading, spacing: 20) {
                // Very large text makes the two cards taller than the screen, so what is going on comes first.
                if textSize.isAccessibilitySize { progress }
                let layout = onMac ? AnyLayout(HStackLayout(alignment: .top, spacing: 20)) : AnyLayout(VStackLayout(spacing: 14))
                layout {
                    startCard("Cut several videos", "scissors", "Pick up to 10. LineCut cuts them one after another.", "Choose videos") { add(.auto) }
                    startCard("Export several cuts", "square.and.arrow.up.on.square", library.projects.isEmpty ? "Once you have some cuts, save or resize them together here." : "Choose cuts to save or resize together.", "Choose cuts", off: library.projects.isEmpty) { tab = .projects; selecting = true }
                }
                .fixedSize(horizontal: false, vertical: true)
                if !textSize.isAccessibilitySize { progress }
                // The taller cards of the dark look leave no room for it on a small iPhone.
                if library.queue.isEmpty, library.newCuts == 0, !(dark && shortPhone) { resting }
            }
            .padding(20).readable(1180)
        }
    }

    /// What goes in the rest of the page, while there is nothing there yet.
    private var resting: some View {
        VStack(spacing: 8) {
            // On a shorter iPhone it would push the words behind the tabs. The cards above are taller in the dark look.
            if onMac || textSize <= .large && hasRoom(dark ? 910 : 840) { Beaver(mood: .calm, height: onMac ? 110 : 90).padding(.bottom, 6) }
            Text("Nothing being cut right now").font(.headline).foregroundStyle(Color.ink)
            Text("The videos you choose line up here, and you see how far each one is.").font(.subheadline).foregroundStyle(Color.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 380).frame(maxWidth: .infinity).padding(.top, onMac ? 72 : 28).accessibilityElement(children: .combine)
    }

    @ViewBuilder private var progress: some View {
        if library.newCuts > 0, !library.isWorking { cutsReady }
        jobs
    }

    /// Side by side, or one below the other when the text is very large.
    private var row: AnyLayout { textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout()) }

    /// Says where the cuts went once Multi is done.
    private var cutsReady: some View {
        let one = library.newCuts == 1
        return row {
            Text(one ? "Your cut is ready" : "Your \(library.newCuts) cuts are ready").font(.display(.headline)).foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button { tab = .projects } label: { Text(one ? "See it" : "See them").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brass).frame(minHeight: 44).contentShape(.rect) }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).card(18)
    }

    // MARK: Projects

    private var projects: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !selecting && !library.projects.isEmpty { if onMac { projectTools } else { searchField } }
                if !folders.isEmpty && search.isEmpty { folderChips }
                jobs
                let shown = found
                if asGrid { grid(shown) } else { LazyVStack(spacing: 12) { ForEach(shown) { entry($0) } } }
                if onMac && !shown.isEmpty {
                    Text(shown.count == library.projects.count ? "\(shown.count) \(shown.count == 1 ? "project" : "projects")" : "Showing \(shown.count) of \(library.projects.count) projects")
                        .font(.footnote).foregroundStyle(Color.muted).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .readable(1180)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if library.projects.isEmpty && library.queue.isEmpty {
                ContentUnavailableView {
                    VStack(spacing: 14) { Beaver(mood: .calm); Text("No projects yet") }
                } description: { Text("Film or import a video and it appears here.") } actions: {
                    Button("Start one") { tab = .home }.plainButton()
                }
            } else if !search.isEmpty, found.isEmpty {
                ContentUnavailableView { Label("No project called “\(search)”", systemImage: "magnifyingglass") } actions: {
                    ForEach(Nearest.words(to: search, in: library.projects.flatMap { $0.title.split(separator: " ").map(String.init) }), id: \.self) { word in Button("Try “\(word)”") { search = word }.plainButton() }
                    Button("Show all projects") { search = "" }.plainButton()
                }
            }
            else if found.isEmpty, filter != "all" {
                ContentUnavailableView { Label("Nothing here", systemImage: "line.3.horizontal.decrease") } actions: { Button("Show all") { filter = "all" }.plainButton() }
            }
        }
    }

    /// Search, what to show, its order, and pictures or rows, all in sight on a Mac.
    private var projectTools: some View {
        HStack(spacing: 12) {
            choices(filter == "all" ? "All projects" : filter == "exported" ? "Exported" : "Not exported", "line.3.horizontal.decrease", "Show") {
                Picker("Show", selection: $filter) { Text("All projects").tag("all"); Text("Exported").tag("exported"); Text("Not exported").tag("waiting") }
            }
            choices(sort.capitalized, "arrow.up.arrow.down", "Sort by") {
                Picker("Sort by", selection: $sort) { Text("Newest").tag("newest"); Text("Name").tag("name"); Text("Longest").tag("longest"); Text("Largest").tag("largest") }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) { layoutButton("Grid", "square.grid.2x2", true); layoutButton("List", "list.bullet", false) }
        }
        .foregroundStyle(Color.ink)
    }

    private func choices(_ title: String, _ symbol: String, _ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        Menu { content().pickerStyle(.inline).labelsHidden() } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Color.muted)
                Text(title).lineLimit(1).fixedSize()
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
            }
            .font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(height: 44).gloss(false, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .flatMenu(nil).accessibilityLabel("\(label), \(title)")
    }

    private func layoutButton(_ title: String, _ symbol: String, _ large: Bool) -> some View {
        Button { asGrid = large } label: {
            Label(title, systemImage: symbol).font(.subheadline.weight(.medium)).foregroundStyle(asGrid == large ? Color.brass : Color.muted)
                .padding(.horizontal, 14).frame(height: 44).background(asGrid == large ? Color.chosen : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .quietButton().keyTag(asGrid == large ? nil : "⌥⌘G", .corner).accessibilityAddTraits(asGrid == large ? .isSelected : [])
    }

    /// In the page, because the system places its own search field over the projects at the bottom.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
            TextField(tab == .tools ? "Find a tool" : "Search", text: $search, prompt: Text(tab == .tools ? "Find a tool or template" : "Name or words you said").foregroundStyle(Color.muted))
                .foregroundStyle(Color.ink).submitLabel(.search).autocorrectionDisabled().focused($finding).onSubmit { if onMac && tab == .tools { openFound() } }
            if !search.isEmpty {
                Button { search = "" } label: { Label("Clear search", systemImage: "xmark.circle.fill").labelStyle(.iconOnly).foregroundStyle(Color.muted).dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(width: 44, height: 44).contentShape(.rect) }
            }
        }
        .padding(.leading, 14).padding(.trailing, search.isEmpty ? 14 : 0).frame(minHeight: 44)
        .background(Color.surface, in: .rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }
    }

    /// The page's name and buttons, which an iPhone keeps in its navigation bar.
    private var macHeader: some View {
        HStack(spacing: 12) {
            sidebarToggle
            VStack(alignment: .leading, spacing: 4) {
                Text(selecting ? (chosen.isEmpty ? "Choose videos" : "\(chosen.count) chosen") : tab == .profile ? "Settings" : tab.rawValue).font(onMac ? heading(34, dark: 30) : .display(.largeTitle)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                if tab == .projects && !selecting { Text("Create, manage and revisit your videos.").font(.subheadline).foregroundStyle(Color.muted) }
                if tab == .tools { Text("Everything LineCut can do, in one place.").font(.subheadline).foregroundStyle(Color.muted) }
                if tab == .batch { Text("Several videos in one go.").font(.subheadline).foregroundStyle(Color.muted) }
                if tab == .surprise { Text("A video made from your own photos. Nothing is saved until you say so.").font(.subheadline).foregroundStyle(Color.muted) }
            }
            Spacer()
            if tab == .tools { searchField.frame(maxWidth: 280).keyTag(search.isEmpty ? "⌘F" : nil) }
            if tab == .projects {
                if !selecting && !library.projects.isEmpty { searchField.frame(maxWidth: 280).keyTag(search.isEmpty ? "⌘F" : nil) }
                if !library.projects.isEmpty { Button(selecting ? "Done" : "Select") { selecting.toggle(); chosen = []; search = "" }.plainButton().keyTag("⌥⌘S", .corner) }
                if !selecting {
                    Button { add(.auto) } label: { Label("New cut", systemImage: "plus") }.mainButton().keyTag("⌘5", .corner).disabled(!canStart)
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, tab == .projects || tab == .tools ? 6 : 0).frame(maxWidth: 1180).frame(maxWidth: .infinity)
    }

    private var arrangeMenu: some View {
        Menu {
            Group {
                Picker("Sort by", systemImage: "arrow.up.arrow.down", selection: $sort) {
                    Text("Newest").tag("newest"); Text("Name").tag("name"); Text("Longest").tag("longest"); Text("Largest").tag("largest")
                }
                Picker("Filter", systemImage: "line.3.horizontal.decrease", selection: $filter) {
                    Text("All").tag("all"); Text("Exported").tag("exported"); Text("Not exported").tag("waiting")
                }
                Picker("View", systemImage: "square.grid.2x2", selection: $asGrid) { Text("List").tag(false); Text("Large pictures").tag(true) }
            }
            .pickerStyle(.menu).menuChoices()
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
                    Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(Color.ink).frame(width: onMac ? 40 : 48, height: onMac ? 44 : 60).contentShape(.rect)
                }
                .flatMenu().padding(.trailing, onMac ? 12 : 0)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityLabel("Options for \(project.title)")
            }
        }
        // The whole row lights up, as all of it opens the project.
        .card().hoverGlow()
        .overlay { if selecting && on { RoundedRectangle(cornerRadius: 24).strokeBorder(Color.brass, lineWidth: 2) } }
    }

    private func entryLabel(_ project: Project) -> some View {
        HStack(spacing: 14) {
            Color.hairline.frame(width: 66, height: 84)
                .overlay { if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() } }
                .clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.title).font(.headline).fewLines(2).multilineTextAlignment(.leading).foregroundStyle(Color.ink)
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
                            .background(folder == name ? Color.ivory : Color.lift, in: .rect(cornerRadius: 10))
                    }
                    .quietButton()
                    .accessibilityAddTraits(folder == name ? .isSelected : [])
                }
            }
        }
    }

    private func grid(_ list: [Project]) -> some View {
        let columns = textSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: onMac ? 264 : 158), spacing: onMac ? 20 : 12, alignment: .top)]
        return LazyVGrid(columns: columns, spacing: 20) {
            ForEach(list) { project in
                if selecting {
                    let on = chosen.contains(project.id)
                    Button { if on { chosen.remove(project.id) } else { chosen.insert(project.id) } } label: { card(project, picked: on) }
                        .quietButton().accessibilityAddTraits(on ? .isSelected : [])
                } else {
                    projectLink(project) { card(project, picked: nil) }
                        .quietButton()
                        .contextMenu { actions(project) }
                        .overlay(alignment: .bottomTrailing) {
                            Menu { actions(project) } label: {
                                Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.body.weight(.semibold)).foregroundStyle(Color.muted)
                                    .frame(width: 40, height: 44).contentShape(.rect)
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
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = project }.tint(.red) // or the trash can is brass beside red words
    }

    /// `picked` is nil outside selection.
    private func card(_ project: Project, picked: Bool?) -> some View {
        let words = project.take.words.count { $0.kind == .word }
        return VStack(alignment: .leading, spacing: 0) {
            Color.stage.aspectRatio(onMac ? 1.75 : 1, contentMode: .fit)
                .overlay {
                    if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() }
                    else { Image(systemName: "film").font(.title).foregroundStyle(Color.muted) }
                }
                .overlay(alignment: .topLeading) {
                    if let picked {
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(picked ? Color.onWalnut : .white)
                            .background(picked ? Color.walnut : .black.opacity(0.6), in: .circle).padding(10).accessibilityHidden(true)
                    } else if project.needsReview || project.exported != nil {
                        Text(project.needsReview ? "To review" : "Exported").font(.caption.weight(.semibold)).foregroundStyle(Color.onWalnut)
                            .padding(.horizontal, 9).padding(.vertical, 5).background(Color.walnut, in: .rect(cornerRadius: 7)).padding(8)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if picked == nil {
                        Image(systemName: "play.fill").font(.system(size: 13)).foregroundStyle(.white).frame(width: 36, height: 36)
                            .background(.black.opacity(0.55), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.2) }.padding(8).accessibilityHidden(true)
                    }
                }
                .framed(10)
            Text(project.title).font(.display(onMac ? .title3 : .headline)).fewLines(onMac ? 1 : 2, reserve: true).multilineTextAlignment(.leading).foregroundStyle(Color.ink)
                .padding(.horizontal, 4).padding(.top, 10).padding(.bottom, 8)
            Rectangle().fill(Color.hairline).frame(height: 0.75)
            // On a narrow card the length matters more than the number of words.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    Label(clock(project.plan.length), systemImage: "clock")
                    if words > 0 { Label("\(words.formatted()) \(words == 1 ? "word" : "words")", systemImage: "doc.text") }
                }
                .fixedSize()
                Label(clock(project.plan.length), systemImage: "clock").fixedSize()
            }
            .font(.footnote.monospacedDigit()).labelIconToTitleSpacing(5).foregroundStyle(Color.muted)
            .padding(.leading, 4).padding(.trailing, 32).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        }
        .padding(.horizontal, onMac ? 12 : 8).padding(.top, onMac ? 12 : 8).padding(.bottom, 4)
        .card(16)
        .overlay { if picked == true { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.brass, lineWidth: 2.5) } }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var jobs: some View {
        if !library.queue.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if library.isPaused {
                    Text(library.queue.count == 1 ? "1 video is still waiting" : "\(library.queue.count) videos are still waiting").font(.display(.headline)).foregroundStyle(Color.ink)
                    Text("LineCut closed before it got to \(library.queue.count == 1 ? "it" : "them").").font(.footnote).foregroundStyle(Color.muted)
                }
                ForEach(library.queue) { job in jobRow(job) }
                if library.isPaused {
                    Button { library.carryOn() } label: { Text("Carry on").font(.headline).foregroundStyle(Color.onWalnut).frame(maxWidth: .infinity) }.mainButton()
                }
                if library.isWorking {
                    row {
                        Text(onMac ? "You can use other apps meanwhile." : "Keep LineCut open. If it closes, the rest will wait here.").font(.footnote).foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        Button(role: .destructive) { library.stopQueue() } label: { Text("Stop all").font(.footnote.weight(.medium)).frame(minHeight: 44).contentShape(.rect) }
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
                Button("Change size or split", systemImage: "rectangle.split.3x1") { exportingBatch = true }
                Button { saveChosen() } label: {
                    Label("Save whole cuts to Photos", systemImage: "photo")
                }
            } label: {
                Label(chosen.isEmpty ? onMac ? "Click the videos you want" : "Tap the videos you want" : "Export \(chosen.count)", systemImage: chosen.isEmpty ? "hand.tap" : "square.and.arrow.up").labelStyle(RoomyLabel()).lineLimit(textSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7).font(.headline).frame(maxWidth: .infinity, minHeight: 34).foregroundStyle(chosen.isEmpty ? Color.muted : Color.onWalnut)
            }
            .mainButton().keyTag("⌘E")
            Button("Delete", systemImage: "trash", role: .destructive, action: deleteChosen)
                .labelStyle(.iconOnly).plainButton().keyTag("⌘⌫", .corner)
        }
        .controlSize(.large).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .disabled(chosen.isEmpty)
    }

    private func jobRow(_ job: Library.Job) -> some View {
        row {
            VStack(alignment: .leading) {
                Text(job.name).bold()
                if let problem = job.problem {
                    Text(problem)
                } else if library.currentJob == job.id {
                    Text("Clip \(library.joiningIndex) of \(job.loads.count) · \(library.stage?.title ?? "Starting")")
                    if case .downloading(let value) = library.stage { ProgressView(value: value) }
                    else { ProgressView() }
                } else { Text("Waiting") }
            }
            .font(.subheadline).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                if job.problem != nil { Button { library.retry(job) } label: { Text("Retry").frame(minHeight: 44).contentShape(.rect) } }
                if textSize.isAccessibilitySize { Spacer() }
                Button { library.dismiss(job) } label: { Label("Remove", systemImage: "xmark").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
            }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color.ink)
    }

}

/// Nothing was cut to make a template, so it only says how long it is.
func cutLine(_ project: Project, long: Double? = nil) -> String {
    let long = long ?? project.plan.length
    return project.template == nil ? cutLine(project.original.length, long) : "\(clock(long)), template"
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
            if problem == nil { Beaver(mood: .cutting, height: 130).padding(.bottom, 12) }
            Text(problem == nil ? stage.title : "That didn't open").font(.display(.title2)).foregroundStyle(Color.ink)
            Text(problem ?? stage.detail).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            Spacer()
            Button(problem == nil ? "Cancel" : "Go back", action: cancel).plainButton()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .backdrop()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if problem == nil, UIApplication.shared.applicationState != .active { Spoken.say("Your video is ready to edit") }
        }
        .onChange(of: problem ?? stage.title) { _, now in Spoken.say(problem == nil ? now : "That didn't open. \(now)") }
        .saysOnReturn { problem == nil ? "Still working. \(stage.title)" : nil }
    }
}
