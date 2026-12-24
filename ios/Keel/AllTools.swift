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
        case .teleprompter: "Teleprompter"; case .camera: "Camera"; case .templates: "Templates"; case .auto: "Auto cut"; case .manual: "Manual edit"; case .describe: "Describe"
        case .bulk: "Bulk"; case .captions: "Captions"; case .titles: "Text"; case .cover: "Cover"; case .shorts: "Shorts"; case .length: "Fit length"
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
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2.weight(.medium)).foregroundStyle(strong ? Color.brass : Color.ink)
                .padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 60).card(16)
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
    private let only: AppTool?

    /// With a tool, only the video has to be chosen.
    init(tool: AppTool? = nil, run: @escaping (AppTool, Project?) -> Void) {
        only = tool
        self.run = run
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if let only { videos(for: only) } else { grid } }
                .navigationDestination(for: AppTool.self) { videos(for: $0) }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ForEach(AppTool.groups, id: \.name) { group in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(group.name).font(.headline).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: textSize.isAccessibilitySize ? 2 : 4), spacing: 16) {
                            ForEach(group.tools) { tool in
                                Button { if tool.start != nil { path = [tool] } else { run(tool, nil) } } label: { AppToolTile(title: tool.title, symbol: tool.symbol) }
                            }
                        }
                    }
                }
                Label("Free, and everything runs on this iPhone.", systemImage: "lock").font(.footnote).foregroundStyle(Color.muted)
            }
            .buttonStyle(.plain).padding(20)
        }
        .background(Color.paper)
        .navigationTitle("All tools")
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
        .navigationTitle(tool.title).navigationBarTitleDisplayMode(.inline)
    }
}
