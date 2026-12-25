import KeelCore
import SwiftUI

/// Where the editor opens when someone came for one thing.
enum EditorStart: Equatable { case tool(EditorView.Tool), describe, shorts, background, speed, cover, check, play }

/// Everything CapAI can do, by the name people look for.
enum AppTool: String, CaseIterable, Identifiable {
    case teleprompter, camera, templates, auto, manual, describe, bulk, captions, titles, cover, shorts, length, speed, background, zoom, music, voiceover, check
    var id: Self { self }

    static let groups: [(name: String, tools: [AppTool])] = [
        ("Start", [.teleprompter, .camera, .templates]),
        ("Cut", [.auto, .manual, .describe, .bulk, .shorts, .length]),
        ("Words and cover", [.captions, .titles, .cover]),
        ("Picture and sound", [.speed, .background, .zoom, .music, .voiceover, .check]),
    ]

    var title: String {
        switch self {
        case .teleprompter: "Teleprompter"; case .camera: "Camera"; case .templates: "TrendFrame"; case .auto: "Auto cut"; case .manual: "Manual edit"; case .describe: "Describe"
        case .bulk: "Multi"; case .captions: "Captions"; case .titles: "Text"; case .cover: "Cover"; case .shorts: "Shorts"; case .length: "Fit length"
        case .speed: "Speed"; case .background: "Background"; case .zoom: "Zoom, color"; case .music: "Music"; case .voiceover: "Voiceover"; case .check: "Check"
        }
    }
    var symbol: String {
        switch self {
        case .teleprompter: "text.viewfinder"; case .camera: "video"; case .templates: "rectangle.on.rectangle.angled"; case .auto: "scissors"; case .manual: "hand.draw"; case .describe: "sparkles"
        case .bulk: "square.stack.3d.up"; case .captions: "captions.bubble"; case .titles: "textformat"; case .cover: "photo.badge.plus"; case .shorts: "iphone"
        case .length: "timer"; case .speed: "gauge.with.dots.needle.67percent"; case .background: "person.crop.rectangle"; case .zoom: "slider.horizontal.3"
        case .music: "music.note"; case .voiceover: "mic"; case .check: "checkmark.seal"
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
        case .zoom: "Zoom at cuts, change the shape and correct color."
        case .music: "Add music or sound effects."
        case .voiceover: "Speak over your video."
        case .check: "Look for problems before you post."
        default: ""
        }
    }
    /// The place in the editor, for tools that work on a video.
    var start: EditorStart? {
        switch self {
        case .teleprompter, .camera, .templates, .auto, .manual, .describe, .bulk: nil
        case .captions: .tool(.captions); case .titles: .tool(.text); case .length: .tool(.length); case .zoom: .tool(.look)
        case .music, .voiceover: .tool(.sound)
        case .cover: .cover; case .shorts: .shorts; case .speed: .speed; case .background: .background; case .check: .check
        }
    }
    /// A new video keeps everything unless the tool is about making it shorter.
    var intent: Intent { self == .shorts || self == .length ? .auto : .manual }
}

/// One tool as a tile with its name below.
struct AppToolTile: View {
    let title: String
    let symbol: String
    var strong = false
    /// The same for every tool, whatever the shape of its picture.
    @ScaledMetric(relativeTo: .title2) private var tall = 56.0
    var body: some View {
        // The raised edge takes 4 of these.
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title2.weight(.medium)).foregroundStyle(strong ? Color.brass : Color.ink)
                .frame(maxWidth: .infinity).frame(height: min(tall, 90)).gloss(false, in: .rect(cornerRadius: 16))
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.ink).multilineTextAlignment(.center).lineLimit(title.contains(" ") ? 2 : 1).minimumScaleFactor(0.6)
        }
        .frame(maxHeight: .infinity, alignment: .top).contentShape(.rect).accessibilityElement(children: .combine)
    }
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

    /// With a tool, only the video has to be chosen.
    init(tool: AppTool? = nil, preview: ((Template) -> Void)? = nil, run: @escaping (AppTool, Project?) -> Void) {
        self.preview = preview
        only = tool
        self.run = run
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if let only { videos(for: only) } else { grid } }
                .navigationDestination(for: AppTool.self) { videos(for: $0) }
                .toolbar { if only != nil { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } } }
        }
        .presentationDragIndicator(.visible)
    }

    @State private var search = ""

    private var matches: [AppTool] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return AppTool.allCases.filter { tool in
            query.isEmpty || tool.title.localizedCaseInsensitiveContains(query)
                || tool.detail.localizedCaseInsensitiveContains(query)
                || (tool == .bulk && ["bulk", "batch"].contains { $0.localizedCaseInsensitiveContains(query) })
                || (tool == .templates && "templates".localizedCaseInsensitiveContains(query))
        }
    }

    /// As few rows as fit, with the tools shared out evenly, so every row fills the width.
    private func rows(_ tools: [AppTool]) -> [[AppTool]] {
        let most = textSize.isAccessibilitySize ? 2 : 4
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
            VStack(alignment: .leading, spacing: 40) {
                let results = matches
                let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
                let found = query.isEmpty || preview == nil ? [Template]() : Template.allCases.filter { $0.matches(query) }
                if results.isEmpty && found.isEmpty { ContentUnavailableView.search(text: search) }
                ForEach(AppTool.groups, id: \.name) { group in
                    let items = group.tools.filter { results.contains($0) }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 15) {
                            Text(group.name).font(.headline).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                            VStack(spacing: 20) {
                                ForEach(rows(items), id: \.first) { row in
                                    HStack(alignment: .top, spacing: 9) {
                                        ForEach(row) { tool in
                                            Button { if tool.start != nil { path = [tool] } else { run(tool, nil) } } label: { AppToolTile(title: tool.title, symbol: tool.symbol).frame(maxWidth: .infinity) }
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
                        Text("TrendFrame").font(.headline).accessibilityAddTraits(.isHeader)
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
            .buttonStyle(SinkButton()).padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 24)
        }
        .backdrop()
        .navigationTitle("All tools").toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            // Search sits beside Close, so it never covers a tool.
            DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } }
        }
        .searchable(text: $search, prompt: "Find a tool or template").searchToolbarBehavior(.minimize)
    }

    private func videos(for tool: AppTool) -> some View {
        List {
            Section {
                Button { run(tool, nil) } label: { Label("New video", systemImage: "plus.circle.fill").font(.headline).frame(minHeight: 44) }.disabled(library.isWorking)
            } footer: { Text(tool.detail) }
            if !library.projects.isEmpty {
                Section("Your projects") {
                    ForEach(library.projects) { project in
                        Button { run(tool, project) } label: {
                            HStack(spacing: 14) {
                                Color.paper.frame(width: 44, height: 58)
                                    .overlay { if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() } }
                                    .clipShape(.rect(cornerRadius: 9)).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(project.title).font(.body.weight(.medium)).foregroundStyle(Color.ink).lineLimit(2)
                                    Text(clock(project.plan.length)).font(.subheadline).foregroundStyle(Color.muted)
                                }
                            }
                            .contentShape(.rect)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).tint(Color.brass).backdrop().navigationTitle(tool.title).navigationBarTitleDisplayMode(.inline)
    }
}
