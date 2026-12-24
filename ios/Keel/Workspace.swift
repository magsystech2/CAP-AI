import PhotosUI
import SwiftUI
import KeelCore

enum Workspace: String, CaseIterable {
    case home = "Home", studio = "AI Studio", camera = "Camera", projects = "Projects", profile = "Profile"
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .studio: "sparkles"
        case .camera: "video.fill"
        case .projects: "rectangle.stack.fill"
        case .profile: "person.crop.circle"
        }
    }
}

struct WorkspaceBar: View {
    @Binding var selection: Workspace
    let busy: Bool
    let record: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Workspace.allCases, id: \.self) { item in
                Button {
                    if item == .camera { record() } else { selection = item }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.icon).font(.headline)
                            .foregroundStyle(item == .camera ? Color.paper : selection == item ? Color.brass : Color.muted)
                            .frame(width: 48, height: 32)
                            .background(item == .camera ? Color.brass : Color.clear, in: .capsule)
                        Text(item.rawValue).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                    }.frame(maxWidth: .infinity, minHeight: 52)
                }
                .disabled(busy && item == .camera)
                .foregroundStyle(selection == item ? Color.brass : Color.muted)
                .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }.padding(.vertical, 7).background(.ultraThinMaterial).overlay(alignment: .top) { Color.hairline.opacity(0.4).frame(height: 1) }
    }
}

struct ImportClip: Identifiable {
    let id = UUID()
    let name: String
    let item: PhotosPickerItem
}

struct ArrangeView: View {
    @Binding var clips: [ImportClip]
    let start: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var together = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Result", selection: $together) {
                        Text("Separate").tag(false)
                        Text("Combine").tag(true)
                    }.pickerStyle(.segmented)
                    Text(together ? "Make one editable project in this order, up to 60 minutes total." : "Make one editable project per clip, up to 60 minutes each.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Drag to reorder · numbered by selection") {
                    ForEach(clips) { clip in
                        Label(clip.name, systemImage: "film")
                    }.onMove { clips.move(fromOffsets: $0, toOffset: $1) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Arrange clips")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Import") { start(together) } }
            }
        }
    }
}

struct IntroView: View {
    let finish: () -> Void
    @State private var edited = true
    @State private var keepPause = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ZStack(alignment: .leading) {
                        LinearGradient(colors: [.mint, .brass, .periwinkle], startPoint: .topLeading, endPoint: .bottomTrailing)
                        CutRibbon()
                        Image(systemName: "scissors").font(.system(size: 38, weight: .medium))
                            .foregroundStyle(Color.paper).padding(24)
                    }.frame(height: 132).clipShape(.rect(cornerRadius: 24)).accessibilityHidden(true)
                    Text("Edit your video by tapping words.").font(.largeTitle.bold()).tracking(-0.7)
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("Example", selection: $edited) {
                            Text("Original · 0:08").tag(false)
                            Text("Edited · " + (keepPause ? "0:06" : "0:04")).tag(true)
                        }.pickerStyle(.segmented)
                        Text("Um, let’s…").strikethrough(edited).foregroundStyle(edited ? Color.muted : Color.ink)
                        Text("Let’s walk through")
                        Button { keepPause.toggle() } label: {
                            Label(edited && !keepPause ? "Restore 2s pause" : "2s pause", systemImage: edited && !keepPause ? "plus" : "pause.fill")
                        }.buttonStyle(.bordered).disabled(!edited)
                        Text("the new studio.")
                    }.font(.headline).padding(18).background(Color.surface, in: .rect(cornerRadius: 20))
                    Text("CapAI suggests cuts. Tap a crossed-out word to bring it back. Your original stays untouched.")
                        .foregroundStyle(Color.muted)
                }.padding(22)
            }
            .background(Color.paper)
            .safeAreaInset(edge: .bottom) {
                Button(action: finish) {
                    Text("Get started").font(.headline).frame(maxWidth: .infinity, minHeight: 34).foregroundStyle(Color.paper)
                }.buttonStyle(.borderedProminent).controlSize(.large).padding(18).background(Color.paper)
            }
            .navigationTitle("CapAI").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Skip", action: finish) }
        }
    }
}

struct PreferencesView: View {
    let replay: () -> Void
    @Environment(Library.self) private var library
    @AppStorage("speechLanguage") private var language = "en-US"
    @AppStorage("cameraGrid") private var grid = false
    @State private var storage: [UUID: Int64] = [:]
    @State private var removing: Project?

    var body: some View {
        List {
            Section("Preferences") {
                Toggle("Camera grid", isOn: $grid)
                LabeledContent("New imports", value: Locale.current.localizedString(forIdentifier: language) ?? language)
                Text("Use the globe above to change the speech language.").font(.caption)
                Button("Replay introduction", action: replay)
            }
            MembershipSection()
            Section("Project storage on this iPhone") {
                ForEach(library.projects.sorted { storage[$0.id, default: 0] > storage[$1.id, default: 0] }) { project in
                    HStack {
                        Text(project.title).lineLimit(2)
                        Spacer()
                        if let bytes = storage[project.id] {
                            Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)).foregroundStyle(.secondary)
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { removing = project }
                            .buttonStyle(.borderless).labelStyle(.iconOnly)
                    }
                }
                if library.projects.isEmpty { Text("No projects yet") }
            }
        }
        .task(id: library.projects.map(\.id)) {
            let folders = library.projects.map { ($0.id, library.folder($0)) }
            let sizes = await Task.detached {
                var result: [UUID: Int64] = [:]
                for (id, url) in folders {
                    let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])
                    result[id] = files?.reduce(Int64(0)) { sum, file in
                        sum + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    }
                }
                return result
            }.value
            if !Task.isCancelled { storage = sizes }
        }
        .confirmationDialog("Delete project and its local media?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { project in
            Button("Delete " + project.title, role: .destructive) { library.delete(project) }
        } message: { _ in Text("Recordings made in CapAI may have no other copy.") }
    }
}
