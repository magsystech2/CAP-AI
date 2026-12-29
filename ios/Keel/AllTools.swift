import KeelCore
import SwiftUI

/// Where the editor opens when someone came for one thing.
enum EditorStart: Equatable { case tool(EditorView.Tool), describe, shorts, background, speed, cover, check, play }

/// Everything LineCut can do, by the name people look for.
enum AppTool: String, CaseIterable, Identifiable {
    case teleprompter, camera, templates, auto, manual, describe, bulk, captions, titles, cover, shorts, length, speed, background, zoom, shape, music, check
    var id: Self { self }

    static let groups: [(name: String, symbol: String, tools: [AppTool])] = [
        ("Start", "arrow.right", [.teleprompter, .camera, .templates]),
        ("Cut", "scissors", [.auto, .manual, .describe, .bulk, .shorts, .length]),
        ("Words and cover", "textformat", [.captions, .titles, .cover]),
        ("Picture and sound", "music.note", [.shape, .speed, .zoom, .background, .music, .check]),
    ]

    var title: String {
        switch self {
        case .teleprompter: "Teleprompter"; case .camera: "Camera"; case .templates: "Templates"; case .auto: "Auto cut"; case .manual: "Manual edit"; case .describe: "Describe"
        case .bulk: "Multi"; case .captions: "Captions"; case .titles: "Text"; case .cover: "Cover"; case .shorts: "Shorts"; case .length: "Fit length"
        case .speed: "Speed"; case .background: "Background"; case .zoom: "Zoom, color"; case .shape: "Shape"; case .music: "Music, voice"; case .check: "Check"
        }
    }
    /// The one icon it has everywhere in the app.
    var symbol: String {
        switch self {
        case .teleprompter: "text.viewfinder"; case .camera: "video"; case .templates: "rectangle.on.rectangle.angled"; case .auto: "scissors"; case .manual: "pencil.line"; case .describe: "sparkles"
        case .bulk: Workspace.batch.icon; case .captions: "captions.bubble"; case .titles: "textformat"; case .cover: "photo.badge.plus"; case .shorts: "iphone"
        case .length: "timer"; case .speed: "gauge.with.dots.needle.67percent"; case .background: "person.crop.rectangle"; case .zoom: "slider.horizontal.3"
        case .shape: "aspectratio"; case .music: "music.note"; case .check: "checkmark.seal"
        }
    }
    /// Said when choosing the video to use it on.
    var detail: String {
        switch self {
        case .captions: "Put your words on the picture."
        case .titles: "Add titles and stickers."
        case .cover: "Pick a frame and add a title."
        case .shorts: "Find short parts and save them as vertical videos."
        case .length: "Shorten a video to 15, 30, 45 or 60 seconds."
        case .speed: "Make it faster or slower."
        case .background: "Blur or darken what is behind you."
        case .zoom: "Zoom at cuts and correct color."
        case .shape: "Make it vertical, square or wide."
        case .music: "Add music, speak over your video, or add sound effects."
        case .check: "Look for problems before you post."
        default: ""
        }
    }
    /// Other names people type for it.
    var aliases: [String] {
        switch self {
        case .auto: ["silence", "pauses", "ums", "first pass"]
        case .manual: ["trim", "split", "timeline"]
        case .bulk: ["bulk", "batch"]
        case .captions: ["subtitles"]
        case .shape: ["aspect ratio", "9:16", "16:9", "1:1", "size"]
        case .music: ["voiceover", "voice over", "song", "tunes"]
        default: []
        }
    }
    /// The place in the editor, for tools that work on a video.
    var start: EditorStart? {
        switch self {
        case .teleprompter, .camera, .templates, .auto, .manual, .describe, .bulk: nil
        case .captions: .tool(.captions); case .titles: .tool(.text); case .length: .tool(.length); case .zoom: .tool(.look)
        case .music: .tool(.sound); case .shape: .tool(.layouts)
        case .cover: .cover; case .shorts: .shorts; case .speed: .speed; case .background: .background; case .check: .check
        }
    }
    /// A new video keeps everything unless the tool is about making it shorter.
    var intent: Intent { self == .shorts || self == .length ? .auto : .manual }
}

struct AllToolsSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var path: [AppTool] = []
    /// The tool, and the video to use it on. Without a video, a new one is needed.
    let run: (AppTool, Project?) -> Void
    private let preview: ((Template) -> Void)?
    private let only: AppTool?
    /// Set where this is a window of its own over the page, which draws its own top.
    private let close: (() -> Void)?
    @FocusState private var finding: Bool

    /// With a tool, only the video has to be chosen.
    init(tool: AppTool? = nil, preview: ((Template) -> Void)? = nil, close: (() -> Void)? = nil, run: @escaping (AppTool, Project?) -> Void) {
        self.preview = preview
        only = tool
        self.close = close
        self.run = run
    }

    var body: some View {
        if let close { window(close) } else { stack }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            Group { if let only { videos(for: only) } else { grid } }
                .navigationDestination(for: AppTool.self) { videos(for: $0) }
                .toolbar { if only != nil { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } } }
        }
        .presentationDragIndicator(.visible)
    }

    @State private var search = ""

    private func window(_ close: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if !path.isEmpty {
                    Button { path = [] } label: { Image(systemName: "chevron.left").frame(width: 32, height: 36).contentShape(.rect) }.accessibilityLabel("Back to all tools")
                }
                Text(path.last?.title ?? "All tools").font(.system(size: 28, weight: .regular, design: .serif)).accessibilityAddTraits(.isHeader)
                Spacer()
                if path.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
                        TextField("Find a tool", text: $search, prompt: Text("Find a tool or template").foregroundStyle(Color.muted)).autocorrectionDisabled().focused($finding)
                    }
                    .font(.subheadline).padding(.horizontal, 12).frame(width: 240, height: 36)
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }
                }
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).frame(width: 36, height: 36)
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline, lineWidth: 1) }.contentShape(.rect)
                }
                    .keyboardShortcut(.cancelAction).accessibilityLabel("Close").help("Close (Esc)")
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 12)
            if let tool = path.last { videos(for: tool).frame(height: 460) } else {
                ViewThatFits(in: .vertical) { tiles; ScrollView { tiles } }
            }
        }
        .quietButton().foregroundStyle(Color.ink).environment(\.popped, true)
        .onAppear { finding = true }
    }

    private var tiles: some View {
        VStack(alignment: .leading, spacing: 14) {
            let results = matches
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
            let found = query.isEmpty || preview == nil ? [Template]() : Template.allCases.filter { $0.matches(query) }
            if results.isEmpty && found.isEmpty { nothing { if $0.start != nil { path = [$0] } else { run($0, nil) } } }
            ForEach(AppTool.groups, id: \.name) { group in
                let items = group.tools.filter { results.contains($0) }
                if !items.isEmpty {
                    section(group.name, group.symbol) {
                        ForEach(items) { tool in ToolButton(title: tool.title, symbol: tool.symbol) { if tool.start != nil { path = [tool] } else { run(tool, nil) } } }
                    }
                }
            }
            if let preview, !found.isEmpty {
                section("Templates", "play.rectangle") { ForEach(found, id: \.self) { template in ToolButton(title: template.title, symbol: "play.rectangle") { preview(template) } } }
            }
            Label("Free, and everything runs on this \(thisDevice).", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted)
        }
        .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 22)
    }

    private func section(_ name: String, _ symbol: String, @ViewBuilder _ items: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading(name: name, symbol: symbol)
            Grid3 { items() }
        }
    }

    /// A fine rule with a star, then the name of what follows.
    private struct Heading: View {
        let name: String
        let symbol: String
        @ScaledMetric(relativeTo: .headline) private var side = 26.0
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Rectangle().fill(Color.hairline).frame(height: 1)
                    Image(systemName: "sparkle").font(.system(size: 9)).foregroundStyle(Color.gold)
                    Rectangle().fill(Color.hairline).frame(height: 1)
                }
                .accessibilityHidden(true)
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.system(size: side * 0.46, weight: .semibold)).foregroundStyle(Color.onWalnut)
                        .frame(width: side, height: side).background(Color.walnut, in: .circle).accessibilityHidden(true)
                    Text(name).font(.system(onMac ? .title3 : .headline, design: .serif)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                }
            }
        }
    }

    private struct Grid3<Content: View>: View {
        @ViewBuilder let content: Content
        var body: some View { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) { content } }
    }

    private struct ToolButton: View {
        let title: String
        let symbol: String
        let act: () -> Void
        var body: some View {
            Button(action: act) {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(onMac ? .system(size: 18) : .body).foregroundStyle(Color.ink).frame(minWidth: 26).accessibilityHidden(true)
                    Text(title).font(onMac ? .system(size: 15) : .subheadline.weight(.medium)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 50)
                .plate(.surface, 10, lit: .chosen)
                .shadow(color: .black.opacity(0.05), radius: 1, y: 1).contentShape(.rect)
            }
            .quietButton()
        }
    }

    private func nothing(_ go: @escaping (AppTool) -> Void) -> some View {
        let titles = AppTool.allCases.flatMap { $0.title.split(separator: " ").map(String.init) }
        let near = Nearest.words(to: search, in: titles)
        let close = AppTool.allCases.filter { tool in near.contains { tool.title.localizedCaseInsensitiveContains($0) } }
        return VStack(alignment: .leading, spacing: 12) {
            Text("No tool called “\(search.trimmingCharacters(in: .whitespacesAndNewlines))”").font(.headline).foregroundStyle(Color.ink)
            Text(close.isEmpty ? "People often start with these:" : "Did you mean:").font(.subheadline).foregroundStyle(Color.muted)
            VStack(spacing: 10) {
                ForEach(close.isEmpty ? [.auto, .captions, .templates] : Array(close.prefix(3))) { tool in
                    ToolButton(title: tool.title, symbol: tool.symbol) { go(tool) }
                }
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
    }

    private var matches: [AppTool] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return AppTool.allCases.filter { tool in
            query.isEmpty || tool.title.localizedCaseInsensitiveContains(query)
                || tool.detail.localizedCaseInsensitiveContains(query)
                || tool.aliases.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// As few rows as fit, with the tools shared out evenly, so every row fills the width.
    private func rows(_ tools: [AppTool]) -> [[AppTool]] {
        let most = textSize.isAccessibilitySize ? 1 : 2
        let count = (tools.count + most - 1) / most
        guard count > 0 else { return [] }
        var rest = tools[...]
        return (0..<count).map { row in
            let size = (rest.count + count - row - 1) / (count - row)
            defer { rest = rest.dropFirst(size) }
            return Array(rest.prefix(size))
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let results = matches
                let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
                let found = query.isEmpty || preview == nil ? [Template]() : Template.allCases.filter { $0.matches(query) }
                if results.isEmpty && found.isEmpty { nothing { if $0.start != nil { path = [$0] } else { run($0, nil) } } }
                ForEach(AppTool.groups, id: \.name) { group in
                    let items = group.tools.filter { results.contains($0) }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Heading(name: group.name, symbol: group.symbol)
                            VStack(spacing: 10) {
                                ForEach(rows(items), id: \.first) { row in
                                    HStack(spacing: 10) {
                                        ForEach(row) { tool in
                                            ToolButton(title: tool.title, symbol: tool.symbol) { if tool.start != nil { path = [tool] } else { run(tool, nil) } }
                                        }
                                    }
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                if let preview, !found.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        Text("Templates").font(.headline).accessibilityAddTraits(.isHeader)
                        ForEach(found, id: \.self) { template in
                            Button { preview(template) } label: {
                                HStack {
                                    Label(template.title, systemImage: "play.rectangle")
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Color.muted)
                                }
                                .frame(minHeight: 44).contentShape(.rect)
                            }
                        }
                    }
                }
                Label("Free, and everything runs on this \(thisDevice).", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted)
            }
            .buttonStyle(SinkButton()).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 24)
        }
        .backdrop()
        .navigationTitle("All tools").toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            // Search sits beside Close, so it never covers a tool.
            DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() }.tint(Color.ink) }
        }
        .searchable(text: $search, prompt: "Find a tool or template").searchToolbarBehavior(.minimize)
    }

    private func videos(for tool: AppTool) -> some View {
        List { Group {
            Section {
                Button { run(tool, nil) } label: { Label("New video", systemImage: "plus.circle.fill").font(.headline).frame(minHeight: 44) }.disabled(library.isWorking)
            } footer: { Text(tool.detail).foregroundStyle(Color.muted) }
            if !library.projects.isEmpty {
                Section {
                    ForEach(library.projects) { project in
                        Button { run(tool, project) } label: {
                            HStack(spacing: 14) {
                                Color.paper.frame(width: 44, height: 58)
                                    .overlay { if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() } }
                                    .clipShape(.rect(cornerRadius: 9)).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(project.title).font(.body.weight(.medium)).foregroundStyle(Color.ink).fewLines(2).multilineTextAlignment(.leading)
                                    Text(clock(project.plan.length)).font(.subheadline).foregroundStyle(Color.muted)
                                }
                            }
                            .contentShape(.rect)
                        }
                    }
                } header: { Text("Your projects").foregroundStyle(Color.muted) }
            }
        }.listRowBackground(Color.surface) }
        .scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle(tool.title).navigationBarTitleDisplayMode(.inline)
    }
}
