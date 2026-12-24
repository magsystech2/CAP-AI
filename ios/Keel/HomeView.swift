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
            else if path.isEmpty, let take = library.recordings.first { notice("A take you filmed isn't in a project yet. It's safe on this iPhone.", "Choose") { waiting = take } }
            screen
        }
        .backdrop()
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
                case .batch: batchTab
                default: home
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .backdrop()
            .navigationTitle(tab == .home ? "CapAI" : selecting ? "\(chosen.count) selected" : tab.rawValue)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbarVisibility(tab == .home ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if tab == .projects && !library.projects.isEmpty {
                    if !selecting { ToolbarItem(placement: .primaryAction) { arrangeMenu } }
                    ToolbarItem(placement: .primaryAction) {
                        Button(selecting ? "Done" : "Select") { withAnimation { selecting.toggle() }; chosen = []; search = "" }
                    }
                }
            }
            .safeAreaBar(edge: .bottom) {
                if selecting { manyButtons.padding(.horizontal, 20).padding(.vertical, 10) }
                else { WorkspaceBar(selection: $tab, busy: library.isWorking) { film() } }
            }
            .navigationDestination(for: UUID.self) { [opening] id in
                if let project = library.projects.first(where: { $0.id == id }) {
                    EditorView(project: project, library: library, start: opening).id(id)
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
        .onChange(of: tab) { _, _ in search = ""; folder = ""; chosen = []; if tab != .projects { selecting = false } }
        .onChange(of: path) { _, now in if now.isEmpty { opening = nil } }
        .task(id: library.projects.map(\.id)) { sizes = await library.sizes() }
        .sheet(isPresented: Binding(get: { !introduced }, set: { if !$0 { introduced = true } })) {
            IntroView { introduced = true }
        }
        .sheet(isPresented: $exportingBatch) {
            BatchStudio(projects: library.projects.filter { chosen.contains($0.id) })
        }
        .sheet(isPresented: $arranging) {
            ArrangeView(clips: $batch) { combine in
                library.enqueue(batch.map { ($0.name, PickedVideo.load($0.item)) }, combine: combine, manual: intent == .manual, plain: plain)
                arranging = false
            }
        }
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
        }
        .sheet(item: $choosing, onDismiss: { afterTools?(); afterTools = nil }) { tool in
            AllToolsSheet(tool: tool) { tool, project in afterTools = { use(tool, on: project) }; choosing = nil }
        }
        .fullScreenCover(item: $templates, onDismiss: { afterTools?(); afterTools = nil }) { choice in
            TemplatesSheet(first: choice.template) { order in afterTools = { make(order) }; templates = nil }
        }
        .sheet(item: $adding, onDismiss: { afterAdding?(); afterAdding = nil }) { [pending] kind in
            AddVideoSheet(intent: kind, tool: pending) { close(kind) { prompting = false; filming = true } } files: { close(kind) { choosingFile = true } } pick: { items in close(kind) { take(items) } }
        }
        .fullScreenCover(isPresented: $filming, onDismiss: { library.findRecordings(); afterFilming?(); afterFilming = nil }) { [prompting] in // captured, or the cover opens with the old value
            CameraView(prompting: prompting, recording: library.shelf.start()) { take in
                afterFilming = { finish(take) }
            } files: { afterFilming = { choosingFile = true } } photos: { items in afterFilming = { take(items) } }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.movie]) { result in
            guard case .success(let url) = result else { return }
            start { try await Task.detached { try copyIn(url, to: .temporaryDirectory) }.value }
        }
        .fullScreenCover(isPresented: .constant(importing != nil)) {
            WorkingView(stage: library.stage ?? .copying, problem: problem) { importing?.cancel(); importing = nil; problem = nil }
        }
        .fullScreenCover(isPresented: .constant(library.saving != nil)) { SavingView() }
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
        if items.count == 1 { start(PickedVideo.load(items[0])) }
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

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                hero
                tools
                if let last = library.projects.first { latest(last) }
                if !library.queue.isEmpty { jobs.padding(.horizontal, 20) }
                templateRow
                if library.projects.count > 1 { recent }
                Label("Your videos stay on this iPhone.", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 20)
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        // The picture fades into exactly this color, so its foot never shows.
        .background(Color.paper, ignoresSafeAreaEdges: .all)
        // Keeps the clock and battery readable once the page scrolls under them.
        .overlay(alignment: .top) { LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom).frame(height: 90).ignoresSafeArea(edges: .top).allowsHitTesting(false) }
    }

    /// A picture as large as the promise, with the ways to start at its foot.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                WaveMark(bar: .white, dot: Color.brass, height: 24).fixedSize()
                Text("CapAI").font(.display(.headline)).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: textSize.isAccessibilitySize ? 90 : 164)
            LiveCut()
            VStack(alignment: .leading, spacing: 14) {
                Button { add(.auto) } label: {
                    Label("Auto cut a video", systemImage: "scissors").font(.headline).foregroundStyle(Color.onIvory)
                        .frame(maxWidth: .infinity, minHeight: 58).padding(.horizontal, 12)
                        .glassEffect(.regular.tint(.ivory).interactive(), in: .capsule).contentShape(.capsule)
                }
                .accessibilityHint(Intent.auto.detail)
                .buttonStyle(.plain).disabled(library.isWorking).opacity(library.isWorking ? 0.6 : 1)
                Text(savedTime >= 1 ? "\(clock(savedTime)) of pauses and retakes cut so far" : "Pauses, ums and retakes, gone in one tap")
                    .font(.footnote).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .padding(.top, 6)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20).padding(.top, 70)
        .background { HeroPicture(dim: textSize.isAccessibilitySize) }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Tools", "All tools") { showsTools = true }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: textSize.isAccessibilitySize ? 2 : 5), spacing: 14) {
                Button { add(.manual) } label: { AppToolTile(title: "Manual", symbol: "hand.draw") }
                    .accessibilityLabel("Manual edit").accessibilityHint(Intent.manual.detail).disabled(library.isWorking)
                Button { add(.describe) } label: { AppToolTile(title: "Describe", symbol: "sparkles") }
                    .accessibilityLabel("Describe an edit").accessibilityHint(Intent.describe.detail).disabled(library.isWorking)
                Button { film(script: true) } label: { AppToolTile(title: "Prompter", symbol: AppTool.teleprompter.symbol) }.accessibilityLabel("Teleprompter")
                Button { choosing = .captions } label: { AppToolTile(title: "Captions", symbol: AppTool.captions.symbol) }
                Button { choosing = .cover } label: { AppToolTile(title: "Cover", symbol: AppTool.cover.symbol) }
            }
            .buttonStyle(.plain).padding(.horizontal, 20)
        }
    }

    /// The last video worked on, one tap away.
    private func latest(_ project: Project) -> some View {
        NavigationLink(value: project.id) {
            HStack(spacing: 14) {
                Color.surface.frame(width: 72, height: 96)
                    .overlay {
                        if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() }
                        else { Image(systemName: "film").foregroundStyle(Color.muted) }
                    }
                    .framed(14)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Keep going").font(.display(.headline)).foregroundStyle(Color.ink)
                    Text(project.title).font(.subheadline).foregroundStyle(Color.ink).lineLimit(1)
                    Text(cutLine(project)).font(.footnote.monospacedDigit()).foregroundStyle(Color.muted).lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").font(.body).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44).background(.white.opacity(0.12), in: .circle).accessibilityHidden(true)
            }
            .padding(12).padding(.trailing, 4).card(24).contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain).contextMenu { actions(project) }.padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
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

    private var recent: some View {
        let wide: CGFloat = textSize.isAccessibilitySize ? 210 : 148
        return VStack(alignment: .leading, spacing: 12) {
            heading("Your cuts", "See all projects") { tab = .projects }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(library.projects.dropFirst().prefix(8)) { project in
                        NavigationLink(value: project.id) { card(project, picked: nil).frame(width: wide) }.contextMenu { actions(project) }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent).scrollTargetBehavior(.viewAligned)
            .buttonStyle(.plain).scrollIndicators(.hidden)
        }
    }

    private func heading(_ title: String, _ label: String, _ all: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.display(.title3)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: all) { Image(systemName: "arrow.right").font(.body.weight(.semibold)).foregroundStyle(Color.ink).frame(width: 44, height: 44).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityLabel(label)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.leading, 20).padding(.trailing, 10)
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
            .padding(20)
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
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if library.projects.isEmpty && library.queue.isEmpty {
                ContentUnavailableView {
                    Label("No projects yet", systemImage: "rectangle.stack")
                } description: { Text("Film or import a video and it appears here.") } actions: {
                    Button("Start one") { tab = .home }.buttonStyle(.glass).controlSize(.large)
                }
            } else if !search.isEmpty, found.isEmpty { ContentUnavailableView.search(text: search) }
            else if found.isEmpty, filter != "all" {
                ContentUnavailableView { Label("Nothing here", systemImage: "line.3.horizontal.decrease") } actions: { Button("Show all") { filter = "all" }.buttonStyle(.glass) }
            }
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
        .background(Color.frost, in: .capsule).overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 0.75) }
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
                NavigationLink(value: project.id) { entryLabel(project) }.buttonStyle(.plain)
                Menu { actions(project) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(Color.ink).frame(width: 48, height: 60).contentShape(.rect)
                }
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
                Button("Smart Bulk Studio", systemImage: "rectangle.split.3x1") { exportingBatch = true }
                Button { library.exportAll(library.projects.map(\.id).filter(chosen.contains)); (chosen, selecting) = ([], false) } label: {
                    Label("Save whole cuts to Photos", systemImage: "photo")
                }
            } label: {
                Label("Export \(chosen.count)", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 34).foregroundStyle(chosen.isEmpty ? Color.muted : Color.onIvory)
            }
            .mainButton()
            Button("Delete", systemImage: "trash", role: .destructive) { deletingMany = true }
                .labelStyle(.iconOnly).buttonStyle(.glass)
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

/// The picture behind the start of Home. It drifts closer, slowly enough to feel like film.
private struct HeroPicture: View {
    /// Large words reach up into the bright sky, so the picture steps back for them.
    let dim: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var near = false
    var body: some View {
        GeometryReader { box in
            let pulled = max(0, box.frame(in: .scrollView).minY)
            Color.black
                .overlay(alignment: .top) {
                    if let image = UIImage(named: "home-hero.jpg") {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: box.size.width, height: box.size.height + pulled).scaleEffect(near ? 1.09 : 1, anchor: .init(x: 0.55, y: 0.5))
                    }
                }
                .overlay {
                    LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.22), .init(color: .clear, location: 0.3), .init(color: Color.paper.opacity(0.62), location: 0.52), .init(color: Color.paper.opacity(0.9), location: 0.76), .init(color: Color.paper, location: 0.97)], startPoint: .top, endPoint: .bottom)
                }
                .overlay { Color.black.opacity(dim ? 0.5 : 0) }
                .frame(height: box.size.height + pulled).clipped().offset(y: -pulled)
        }
        .accessibilityHidden(true)
        .onAppear { if !still { withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { near = true } } }
    }
}

extension View {
    /// A picture with the soft corners and thin lit edge all of them share.
    func framed(_ radius: Double = 20) -> some View {
        clipShape(.rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(0.12), lineWidth: 0.75) }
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
            Button(problem == nil ? "Cancel" : "Go back", action: cancel).buttonStyle(.glass).controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .backdrop()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
