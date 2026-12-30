import KeelCore
import SwiftUI
import StoreKit
import PhotosUI

struct StoryStudio: View {
    let model: EditorModel
    @State private var seconds = 30
    @State private var candidates: [StoryIdea] = []
    @State private var snapshot: Project?
    @State private var status = ""
    @State private var trouble = ""
    @State private var ranking = false
    @State private var saved = Set<Int>()

    var body: some View {
        Form { Group {
            Section {
                Picker("Approximate duration", selection: $seconds) {
                    ForEach([15, 30, 60], id: \.self) { Text("\($0)s").tag($0) }
                }.pickerStyle(.segmented).disabled(ranking)
                if !candidates.isEmpty {
                    Button(ranking ? "Ranking…" : "Choose up to three with on-device AI") { ranking = true }
                        .dims().disabled(ranking || candidates.count < 2)
                }
                if !status.isEmpty { Text(status) }
            } footer: {
                Text("Local suggestions favor questions, numbers and complete sentences. AI can rank the first 12 by opening and payoff. Locked words must fit in the same section.").foregroundStyle(Color.muted)
            }
            ForEach(candidates) { idea in
                Section {
                    Text(idea.text).lineLimit(8).padding(.vertical, onMac ? 6 : 0)
                    Button(saved.contains(idea.id) ? "Saved in Projects" : "Save vertical draft") {
                        guard snapshot == model.project, let edits = model.project.isolate(Set(idea.words.map(\.id))) else {
                            trouble = "The edit changed. Reopen Story Studio."
                            return
                        }
                        let ok = model.saveCopy(title: model.project.title + " · Short \(idea.id + 1)") { copy in
                            copy.edits = edits
                            copy.finish.shape = .tall
                            copy.finish.whole = false
                            copy.look.style = .pop
                            copy.cutaway = nil
                            copy.videoLayers = []
                            copy.overlays = []
                            copy.sounds.removeAll { $0.kind != .music }
                        }
                        if ok { saved.insert(idea.id) }
                        else { trouble = "Couldn’t save the draft. Check storage." }
                    }.dims().disabled(saved.contains(idea.id) || ranking)
                }
            }
            Text("Drafts keep background music and omit extra video, graphics, voiceovers and effects. Your source project stays unchanged.").font(.caption).foregroundStyle(Color.muted)
        }.listRowBackground(Color.surface) }
        .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).backdrop().messageBar($trouble).navigationTitle("Story Studio")
        .task(id: seconds) {
            let p = model.project, duration = Double(seconds)
            candidates = []
            saved = []
            status = "Finding sections…"
            let choices = await Task.detached { p.storyIdeas(seconds: duration) }.value
            guard !Task.isCancelled else { return }
            candidates = choices
            snapshot = p
            status = choices.isEmpty ? "No eligible speech. Check the transcript and locks." : ""
        }
        .task(id: ranking) {
            guard ranking else { return }
            defer { ranking = false }
            do {
                let choices = try await StoryIdea.rank(candidates)
                try Task.checkCancellation()
                guard !choices.isEmpty else { status = "No AI matches. Showing local suggestions."; return }
                candidates = choices
                status = "On-device picks · strongest opening first"
            } catch { status = "AI unavailable. Local suggestions remain available." }
        }
    }
}

enum CreatorDefaults {
    static let kits = "studio.kits.v1"
    static let chosen = "studio.defaultKit.v1"
    static func read(_ data: Data) -> [BrandPreset] {
        (try? JSONDecoder().decode([BrandPreset].self, from: data)) ?? []
    }
    static func logo(_ id: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "CreatorLogos").appending(path: id.uuidString + ".png")
    }

    static func attachLogo(_ kit: BrandPreset, project: inout Project, folder: URL) throws {
        let source = logo(kit.id)
        let name = "photo-kit-" + kit.id.uuidString + ".png"
        guard FileManager.default.fileExists(atPath: source.path),
              !project.overlays.contains(where: { $0.file == name }) else { return }
        let destination = folder.appending(path: name)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.copyItem(at: source, to: destination)
        }
        var mark = Overlay(kind: .photo, file: name, size: 0.13, start: project.plan.source(at: 0))
        mark.x = 0.13
        mark.y = 0.14
        // For the whole video, also when it gets longer later.
        (mark.length, mark.hold) = (project.plan.length, .all)
        project.overlays.append(mark)
    }

    static func apply(to project: inout Project, folder: URL) throws {
        let store = UserDefaults.standard
        guard let id = store.string(forKey: chosen), let data = store.data(forKey: kits),
              let kit = read(data).first(where: { $0.id.uuidString == id }) else { return }
        let plain = project
        kit.apply(to: &project)
        try attachLogo(kit, project: &project, folder: folder)
        project.setApart(since: plain)
    }
}

struct CreatorProfiles: View {
    let model: EditorModel
    @Environment(\.docked) private var docked
    @AppStorage(CreatorDefaults.kits) private var data = Data()
    @AppStorage(CreatorDefaults.chosen) private var active = ""
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var name = ""
    @State private var handle = ""
    @State private var logoItem: PhotosPickerItem?
    @State private var png: Data?
    @State private var status = ""
    @State private var deleting: BrandPreset?
    private var kits: [BrandPreset] { CreatorDefaults.read(data) }
    var body: some View {
        Form { Group {
            Section {
                TextField("Profile name", text: $name, prompt: Text("Profile name").foregroundStyle(Color.muted))
                TextField("Optional opening handle", text: $handle, prompt: textSize.hint("Optional opening handle", "Your handle"))
                PhotosPicker(selection: $logoItem, matching: .images) {
                    Label(png == nil ? "Optional logo" : "Replace logo", systemImage: "photo")
                }
                if png != nil { Button("Remove selected logo") { png = nil; logoItem = nil } }
                Button("Save profile", systemImage: "checkmark") {
                    endTyping()
                    let kit = BrandPreset(name: String(name.prefix(48)), project: model.project, handle: String(handle.prefix(40)))
                    let url = CreatorDefaults.logo(kit.id)
                    if let png {
                        do {
                            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try png.write(to: url, options: .atomic)
                        } catch { status = "Couldn’t save the logo."; return }
                    }
                    if write(kits + [kit]) {
                        name = ""; handle = ""; png = nil; logoItem = nil
                        status = "Saved on this device."
                    } else { try? FileManager.default.removeItem(at: url) }
                }.dims(icon: true).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (logoItem != nil && png == nil))
                Text("Stores captions, framing, color, speed, audio settings and pacing. No clips or transcript are stored.").font(.caption).foregroundStyle(Color.muted)
            } header: { Text("Save this edit as a profile").foregroundStyle(Color.muted) }
            ForEach(kits) { kit in
                Section(kit.name) {
                    if !kit.handle.isEmpty { Text(kit.handle) }
                    Button("Apply to this edit") {
                        var copy = model.project
                        kit.apply(to: &copy)
                        do {
                            try CreatorDefaults.attachLogo(kit, project: &copy, folder: model.file("poster.jpg").deletingLastPathComponent())
                            model.update { $0 = copy }
                            status = "Applied " + kit.name
                        } catch { status = "Couldn’t copy the logo. Check storage." }
                    }
                    Button("Remember current style in this profile") {
                        var replacement = BrandPreset(name: kit.name, project: model.project, handle: kit.handle)
                        replacement.id = kit.id
                        if write(kits.map { $0.id == kit.id ? replacement : $0 }) { status = "Updated " + kit.name }
                    }
                    Toggle("Use for new imports", isOn: Binding(get: { active == kit.id.uuidString },
                        set: { active = $0 ? kit.id.uuidString : "" }))
                    Button("Delete profile", role: .destructive) { deleting = kit }
                }
            }
            if model.canUndo { Button("Undo last edit") { model.undo() } }
        }.listRowBackground(Color.frost) }
        .rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).background { (docked ? Color.surface : Color.paper).ignoresSafeArea() }
        .toolPage(docked).messageBar($status).navigationTitle("Brand")
        .popup { $0.alert("Delete this profile?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { kit in
            Button("Delete", role: .destructive) { delete(kit) }
            Button("Cancel", role: .cancel) {}
        } message: { kit in Text("“\(kit.name)” is removed. Videos you styled with it stay as they are.") } }
        .task(id: logoItem) {
            guard let item = logoItem else { return }
            png = nil
            var data: Data?, why: (any Error)?
            do { data = try await item.handed(Data.self) } catch { why = error }
            guard !Task.isCancelled else { return }
            guard let data, let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
                status = "Couldn’t load the logo. " + PickTrouble.why(1, why); logoItem = nil; return
            }
            let scale = min(1, 640 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            png = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    private func delete(_ kit: BrandPreset) {
        guard write(kits.filter { $0.id != kit.id }) else { return }
        if active == kit.id.uuidString { active = "" }
        try? FileManager.default.removeItem(at: CreatorDefaults.logo(kit.id))
        status = "Deleted " + kit.name
    }

    private func write(_ list: [BrandPreset]) -> Bool {
        do { data = try JSONEncoder().encode(list); return true }
        catch { status = "Couldn’t save the profiles."; return false }
    }
}

/// Only expose a storefront when the app owner supplies a group and approved policy links.
struct MembershipSection: View {
    private func setting(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }
    private func link(_ key: String) -> URL? {
        guard let value = setting(key), let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
    var body: some View {
        if let privacy = link("CapAIPrivacyURL"), let terms = link("CapAITermsURL") {
            Section {
                Link("Privacy policy", destination: privacy)
                Link("Terms of use", destination: terms)
                if let group = setting("CapAISubscriptionGroup") {
                    NavigationLink("Membership") { MembershipView(group: group, privacy: privacy, terms: terms) }
                }
            } header: { Text("Account").foregroundStyle(Color.muted) }
        }
    }
}

private struct MembershipView: View {
    let group: String
    let privacy: URL
    let terms: URL
    @State private var entitled = false
    @State private var manage = false
    var body: some View {
        VStack {
            if entitled {
                Label("Membership active", systemImage: "checkmark.seal.fill")
                Button("Manage subscription") { manage = true }
            } else {
                SubscriptionStoreView(groupID: group)
                    .storeButton(.visible, for: .restorePurchases)
                    .subscriptionStorePolicyDestination(url: privacy, for: .privacyPolicy)
                    .subscriptionStorePolicyDestination(url: terms, for: .termsOfService)
            }
        }
        .manageSubscriptionsSheet(isPresented: $manage)
        .subscriptionStatusTask(for: group) { state in
            if let statuses = state.value {
                entitled = statuses.contains { status in
                    guard case .verified(let transaction) = status.transaction,
                          transaction.revocationDate == nil, !transaction.isUpgraded else { return false }
                    return status.state == .subscribed || status.state == .inGracePeriod
                }
            }
        }
    }
}
