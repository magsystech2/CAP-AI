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
    /// What it does, on its button on a Mac and when choosing the video to use it on.
    var detail: String {
        switch self {
        case .teleprompter: "Read your script while you film."
        case .camera: "Film a take."
        case .templates: "Start from a ready-made design."
        case .auto: "Take out pauses, ums and retakes."
        case .manual: "Nothing is cut until you cut it."
        case .describe: "Say in words what to change."
        case .bulk: "Cut or save several videos in one go."
        case .captions: "Put your words on the picture."
        case .titles: "Add titles and stickers."
        case .cover: "Pick a frame and add a title."
        case .shorts: "Save short parts as vertical videos."
        case .length: "Make it 15, 30, 45 or 60 seconds long."
        case .speed: "Make it faster or slower."
        case .background: "Blur or darken what is behind you."
        case .zoom: "Zoom at cuts and correct color."
        case .shape: "Make it vertical, square or wide."
        case .music: "Add music, your voice or sounds."
        case .check: "Look for problems before you post."
        }
    }
    /// Other names people type for it.
    var aliases: [String] {
        switch self {
        case .camera: ["film", "record"]
        case .templates: ["photos", "slideshow", "reels"]
        case .describe: ["ask"]
        case .auto: ["silence", "pauses", "ums", "first pass"]
        case .manual: ["trim", "split", "timeline"]
        case .bulk: ["bulk", "batch"]
        case .length: ["shorten", "shorter"]
        case .captions: ["subtitles"]
        case .shape: ["aspect ratio", "9:16", "16:9", "1:1", "size"]
        case .music: ["voiceover", "voice over", "song", "tunes"]
        default: []
        }
    }
    /// What a search finds. Those with the word in their name come first, then those also called that.
    static func found(_ search: String) -> [AppTool] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allCases }
        func has(_ text: String) -> Bool { text.localizedCaseInsensitiveContains(query) }
        let named = allCases.filter { has($0.title) }, called = allCases.filter { !named.contains($0) && $0.aliases.contains(where: has) }
        return named + called + allCases.filter { !named.contains($0) && !called.contains($0) && has($0.detail) }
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

/// Every tool, as a page like Projects.
struct AllToolsView<Field: View>: View {
    @Environment(Library.self) private var library
    @Environment(\.dynamicTypeSize) private var textSize
    let search: String
    let open: (AppTool) -> Void
    /// Shows a template full screen.
    let preview: (Template) -> Void
    /// The search on an iPhone. A Mac has it beside the page's name.
    @ViewBuilder let field: Field

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var columns: Int { textSize.isAccessibilitySize ? 1 : onMac ? 3 : 2 }
    private var gap: Double { onMac ? 12 : 10 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: onMac ? 22 : 18) {
                field
                let tools = AppTool.found(search), found = query.isEmpty ? [Template]() : Template.allCases.filter { $0.matches(query) }
                if tools.isEmpty && found.isEmpty { nothing }
                ForEach(AppTool.groups, id: \.name) { group in
                    let items = group.tools.filter { tools.contains($0) }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Heading(name: group.name, symbol: group.symbol)
                            grid(items) { button($0) }
                        }
                    }
                }
                if !found.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Heading(name: "Templates", symbol: AppTool.templates.symbol)
                        if onMac { grid(found) { template in ToolButton(title: template.title, symbol: "play.rectangle") { preview(template) } } } else { list(found) }
                    }
                }
                Label("Free, and everything runs on this \(thisDevice).", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 20).padding(.vertical, 12).readable(1180)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// What starts something new waits until Multi is done. A tool for a video can still be used on a project.
    private func button(_ tool: AppTool) -> some View {
        ToolButton(title: tool.title, detail: tool.detail, symbol: tool.symbol) { open(tool) }
            .dims().disabled(library.isWorking && tool.start == nil && tool != .bulk)
    }

    private func grid<Item: Hashable>(_ items: [Item], @ViewBuilder _ button: @escaping (Item) -> some View) -> some View {
        VStack(spacing: gap) {
            ForEach(rows(items), id: \.first) { row in
                HStack(spacing: gap) {
                    ForEach(row, id: \.self) { button($0) }
                    // What a search finds stays as wide as it was.
                    if onMac { ForEach(row.count..<max(columns, row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// As few rows as fit. An iPhone shares the tools out evenly, so every row fills the width.
    private func rows<Item>(_ items: [Item]) -> [[Item]] {
        let count = (items.count + columns - 1) / columns
        var rest = items[...]
        return (0..<count).map { row in
            let size = onMac ? columns : (rest.count + count - row - 1) / (count - row)
            defer { rest = rest.dropFirst(size) }
            return Array(rest.prefix(size))
        }
    }

    private func list(_ found: [Template]) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(found, id: \.self) { template in
                Button { preview(template) } label: {
                    HStack {
                        Label(template.title, systemImage: "play.rectangle")
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.muted).accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(SinkButton())
            }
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

    private struct ToolButton: View {
        let title: String
        /// Only a Mac has the room for it.
        var detail = ""
        let symbol: String
        let act: () -> Void
        var body: some View {
            Button(action: act) {
                HStack(spacing: onMac ? 12 : 10) {
                    Image(systemName: symbol).font(onMac ? .system(size: 18) : .body).foregroundStyle(Color.ink).frame(minWidth: 26, maxWidth: onMac ? 26 : nil).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(onMac ? .system(size: 15, weight: .medium) : .subheadline.weight(.medium)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.6)
                        if onMac && !detail.isEmpty { Text(detail).font(.system(size: 13)).foregroundStyle(Color.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, onMac ? 14 : 12).padding(.trailing, onMac ? 14 : 8).padding(.vertical, onMac ? 12 : 6).frame(maxWidth: .infinity, minHeight: onMac && !detail.isEmpty ? 64 : 50, maxHeight: .infinity)
                .plate(.surface, 10, lit: .chosen)
                .shadow(color: .black.opacity(0.05), radius: 1, y: 1).contentShape(.rect)
            }
            .quietButton()
        }
    }

    private var nothing: some View {
        let titles = AppTool.allCases.flatMap { $0.title.split(separator: " ").map(String.init) }
        let near = Nearest.words(to: search, in: titles)
        let close = AppTool.allCases.filter { tool in near.contains { tool.title.localizedCaseInsensitiveContains($0) } }
        return VStack(alignment: .leading, spacing: 12) {
            Text("No tool called “\(query)”").font(.headline).foregroundStyle(Color.ink)
            Text(close.isEmpty ? "People often start with these:" : "Did you mean:").font(.subheadline).foregroundStyle(Color.muted)
            VStack(spacing: 10) { ForEach(close.isEmpty ? [.auto, .captions, .templates] : Array(close.prefix(3))) { button($0) } }
        }
        .frame(maxWidth: 420, alignment: .leading)
    }
}

/// Asks which video a tool is for: a new one, or one of the projects.
struct ToolVideoSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let tool: AppTool
    /// Set where this is a window over the page on a Mac.
    var close: (() -> Void)?
    /// Without a project, a new video is needed.
    let run: (Project?) -> Void

    var body: some View { if let close { window(close) } else { sheet } }

    private var sheet: some View {
        NavigationStack {
            videos.backdrop().navigationTitle(tool.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }

    private func window(_ close: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text(tool.title).font(.system(size: 28, weight: .regular, design: .serif)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                        .overlay { Circle().strokeBorder(Color.accentSoft, lineWidth: 1) }.contentShape(.circle)
                }
                .quietButton(15).keyboardShortcut(.cancelAction).accessibilityLabel("Close").help("Close (Esc)")
            }
            Text(tool.detail).font(.system(size: 15)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 20)
            Button { run(nil) } label: {
                HStack(spacing: 18) {
                    Image(systemName: "plus").font(.system(size: 20, weight: .medium)).frame(width: 34).accessibilityHidden(true)
                    Text("New video").font(.system(size: 18, weight: .medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.onWalnut).padding(.horizontal, 20).frame(height: 64).solid(.rect(cornerRadius: 12)).contentShape(.rect)
            }
            .dims().disabled(library.isWorking)
            Text("Or one of your projects").font(.system(size: 15, weight: .medium)).accessibilityAddTraits(.isHeader).padding(.top, 22).padding(.bottom, 8)
            // As tall as its rows, up to four and a half, so it shows that there are more.
            ScrollView { LazyVStack(spacing: 0) { ForEach(library.projects) { project in Button { run(project) } label: { row(project).padding(8) } } } }
                .frame(height: min(Double(library.projects.count), 4.5) * 74).padding(.horizontal, -8)
        }
        .quietButton(12).foregroundStyle(Color.ink).padding(28)
    }

    private var videos: some View {
        List { Group {
            Section {
                Button { run(nil) } label: { Label("New video", systemImage: "plus.circle.fill").font(.headline).frame(minHeight: 44) }.dims(icon: true).disabled(library.isWorking)
            } footer: { Text(tool.detail).foregroundStyle(Color.muted) }
            Section {
                ForEach(library.projects) { project in
                    Button { run(project) } label: { row(project) }
                }
            } header: { Text("Your projects").foregroundStyle(Color.muted) }
        }.listRowBackground(Color.surface) }
        .closeToTitle().scrollContentBackground(.hidden).tint(Color.brass)
    }

    private func row(_ project: Project) -> some View {
        HStack(spacing: 14) {
            Color.warm.frame(width: 44, height: 58)
                .overlay { if let image = UIImage(contentsOfFile: library.poster(project).path) { Image(uiImage: image).resizable().scaledToFill() } }
                .clipShape(.rect(cornerRadius: 9)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title).font(.body.weight(.medium)).foregroundStyle(Color.ink).fewLines(2).multilineTextAlignment(.leading)
                Text(clock(project.plan.length)).font(.subheadline).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}
