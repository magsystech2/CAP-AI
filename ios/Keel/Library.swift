import AVFoundation
import KeelCore
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video handed over by Photos, copied somewhere CapAI can keep it.
struct PickedVideo: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let name = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(name)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}

extension PickedVideo {
    static func load(_ item: PhotosPickerItem) -> Library.Load {
        {
            guard let video = try await item.loadTransferable(type: PickedVideo.self) else { throw MediaError.unreadable }
            return video.url
        }
    }
}

/// Copies a file the person chose in Files, keeping its type.
func copyIn(_ url: URL, to folder: URL) throws -> URL {
    let open = url.startAccessingSecurityScopedResource()
    defer { if open { url.stopAccessingSecurityScopedResource() } }
    let copy = folder.appending(path: "\(UUID().uuidString).\(url.pathExtension)")
    try FileManager.default.copyItem(at: url, to: copy)
    return copy
}

@MainActor @Observable
final class Library {
    enum Stage: Equatable {
        case copying, listening, downloading(Double), reading, looking, part(Int, Int)
        var title: String {
            switch self {
            case .copying: "Copying your video"
            case .listening: "Finding the pauses"
            case .downloading: "Getting Apple's speech model"
            case .reading: "Reading the words"
            case .part(let i, let n): "Reading section \(i) of \(n)"
            case .looking: "Looking for product shots"
            }
        }
        var detail: String {
            switch self {
            case .copying: "The original in Photos stays as it is."
            case .listening, .reading, .looking, .part: "This happens on your iPhone. Nothing is uploaded."
            case .downloading(let done): "\(Int(done * 100))%. This is only needed once."
            }
        }
    }

    private(set) var projects: [Project] = []
    private(set) var stage: Stage?
    private let root = URL.applicationSupportDirectory.appending(path: "Projects")

    private(set) var unsaved: Set<UUID> = []
    var storageNotice: String?

    init() {
        // A single export stays available for ShareLink until the next export or launch.
        ProjectStore.removeAllExports()
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            var recovered = 0, unavailable = 0
            for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
                let store = ProjectStore(folder: folder)
                do {
                    let result = try store.load()
                    projects.append(result.project)
                    if result.recovered { recovered += 1; try? store.repair(with: result.project) }
                } catch { if !store.isEmpty { unavailable += 1 } }
            }
            projects.sort { $0.created > $1.created }
            var notices: [String] = []
            if recovered > 0 { notices.append("Recovered \(recovered) \(recovered == 1 ? "cut" : "cuts") from backup. The latest change may be missing.") }
            if unavailable > 0 { notices.append("Couldn't open \(unavailable) \(unavailable == 1 ? "cut" : "cuts"). The files were left in place.") }
            if !notices.isEmpty { storageNotice = notices.joined(separator: " ") }
        } catch { storageNotice = "Couldn't open your cuts. Check your storage, then reopen CapAI." }
    }

    func folder(_ project: Project) -> URL { root.appending(path: project.id.uuidString) }
    func poster(_ project: Project) -> URL { folder(project).appending(path: "poster.jpg") }

    /// The store of the project being edited, which remembers its last good revision.
    private var store: ProjectStore?
    private func store(_ project: Project) -> ProjectStore {
        if let store, store.folder == folder(project) { return store }
        let fresh = ProjectStore(folder: folder(project))
        store = fresh
        return fresh
    }

    func save(_ project: Project) {
        // Keep failed edits in memory so returning to the library doesn't discard them.
        if let index = projects.firstIndex(where: { $0.id == project.id }) { projects[index] = project }
        else { projects.insert(project, at: 0) }
        do {
            try store(project).save(project)
            unsaved.remove(project.id)
        } catch { unsaved.insert(project.id) }
    }

    func retrySaves() {
        for project in projects.filter({ unsaved.contains($0.id) }) { save(project) }
    }

    func delete(_ project: Project) {
        do { try store(project).delete() }
        catch { storageNotice = "Couldn't delete \(project.title). Try again."; return }
        store = nil
        unsaved.remove(project.id)
        projects.removeAll { $0.id == project.id }
    }

    func source(_ project: Project) -> URL { folder(project).appending(path: project.clips[0].file) }

    typealias Load = @Sendable () async throws -> URL

    func add(_ load: @escaping Load, brief: String = "") async throws -> Project {
        stage = .copying
        defer { stage = nil }
        let url = try await load()
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try await Media.info(Self.asset(url))
        let read = try await analyze(url, info: info)
        let title = "Take, " + Date.now.formatted(.dateTime.month().day().hour().minute())
        var clip = read.clip
        clip.file = "clip-\(UUID().uuidString).\(url.pathExtension)"
        var project = Project(title: title, clip: clip, take: read.take, hasTranscript: read.heard != nil, hearsFillers: read.heard ?? false)
        project.brief = brief
        if let name = project.openingWords { project.title = name }
        try FileManager.default.createDirectory(at: folder(project), withIntermediateDirectories: true)
        let generator = AVAssetImageGenerator(asset: Self.asset(url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        if let image = try? await generator.image(at: CMTime(seconds: min(1, info.duration / 2), preferredTimescale: 600)).image {
            try? UIImage(cgImage: image).jpegData(compressionQuality: 0.8)?.write(to: poster(project))
        }
        do { try FileManager.default.moveItem(at: url, to: source(project)) }
        catch { try? FileManager.default.removeItem(at: folder(project)); throw error }
        save(project)
        return project
    }

    /// Reads another video and hands it back, ready to join the end of a project.
    func read(_ load: @escaping Load, for project: Project) async throws -> (clip: Clip, take: Take, heard: Bool) {
        stage = .copying
        defer { stage = nil }
        let url = try await load()
        defer { try? FileManager.default.removeItem(at: url) }
        let read = try await analyze(url, info: try await Media.info(Self.asset(url)))
        var clip = read.clip
        clip.file = "clip-\(UUID().uuidString).\(url.pathExtension)"
        try FileManager.default.moveItem(at: url, to: folder(project).appending(path: clip.file))
        return (clip, read.take, read.heard != nil)
    }

    /// Reads the words again after a failed first try. Edits belong to the old words, so they start over.
    func readAgain(_ project: Project) async throws -> Project {
        defer { stage = nil }
        var next = project
        for (index, clip) in project.clips.enumerated() {
            let read = try await analyze(folder(project).appending(path: clip.file), info: clip.info)
            var fresh = read.clip
            fresh.file = clip.file
            if index == 0 {
                next = Project(title: project.title, clip: fresh, take: read.take, hasTranscript: read.heard != nil, hearsFillers: read.heard ?? false)
            } else { next.add(fresh, read.take) }
        }
        (next.id, next.created, next.look, next.finish) = (project.id, project.created, project.look, project.finish)
        (next.overlays, next.sounds, next.brief, next.edits.tightness) = (project.overlays, project.sounds, project.brief, project.edits.tightness)
        next.cutaway = project.cutaway
        return next
    }

    func rename(_ project: Project, _ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var next = project
        next.title = title
        save(next)
    }

    func duplicate(_ project: Project) {
        var copy = project
        (copy.id, copy.created, copy.exported, copy.title) = (UUID(), .now, nil, project.title + " copy")
        let destination = folder(copy)
        do {
            let files = try FileManager.default.contentsOfDirectory(at: folder(project), includingPropertiesForKeys: nil)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            for file in files where !ProjectStore.manifests.contains(file.lastPathComponent) {
                try FileManager.default.copyItem(at: file, to: destination.appending(path: file.lastPathComponent))
            }
            save(copy)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            storageNotice = "Couldn't duplicate \(project.title). Check your storage."
        }
    }

    // MARK: Export

    /// The one finished video kept for sharing. The next export replaces it, so they don't pile up.
    private var lastExport: URL?

    func export(_ project: Project, shortSide: Double, onProgress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> (URL, inPhotos: Bool) {
        let folder = folder(project), plan = project.plan
        // Only a lower bound. Final size depends on the encoder and the footage.
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: folder.path)
        if let free = attrs?[.systemFreeSize] as? NSNumber, free.int64Value < 32 * 1024 * 1024 {
            throw MediaError.exportFailed("Less than 32 MB free. Free up storage and try again.")
        }
        let video = try await CutVideo.build(project, plan: plan, folder: folder, painter: CaptionPainter(project, plan: plan, folder: folder),
                                             finish: project.finish, sounds: project.sounds, shortSide: shortSide)
        try Task.checkCancellation()
        if let lastExport { ProjectStore.removeExport(lastExport) }
        let url = try ProjectStore.exportURL()
        lastExport = url
        do {
            try await video.export(to: url) { done in Task { @MainActor in onProgress(done) } }
            try Task.checkCancellation()
            let inPhotos = await saveToPhotos(url)
            // Stopped before Photos had it: nothing was saved. Afterwards it is there, so it counts.
            if !inPhotos { try Task.checkCancellation() }
            return (url, inPhotos)
        } catch {
            ProjectStore.removeExport(url)
            throw error
        }
    }

    private func saveToPhotos(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard !Task.isCancelled, status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges { _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            return true
        } catch { return false }
    }

    struct Saving {
        let id = UUID()
        var count: Int
        var number = 1
        var progress = 0.0
        var saved = 0
        var failed: [String] = []
        var finished = false
        var blocked = false
    }
    private(set) var saving: Saving?
    private var savingTask: Task<Void, Never>?

    func exportAll(_ ids: [UUID]) {
        let run = Saving(count: ids.count)
        saving = run
        // A stopped run can finish late, and must not touch the one after it.
        let note: @MainActor @Sendable ((inout Saving) -> Void) -> Void = { [self] edit in
            guard var now = saving, now.id == run.id else { return }
            edit(&now)
            saving = now
        }
        savingTask = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            for (index, id) in ids.enumerated() {
                guard !Task.isCancelled, let project = projects.first(where: { $0.id == id }) else { continue }
                note { $0.number = index + 1; $0.progress = 0 }
                do {
                    let (url, inPhotos) = try await export(project, shortSide: 1080) { done in note { $0.progress = done } }
                    ProjectStore.removeExport(url)
                    guard inPhotos else { note { $0.blocked = true }; break }
                    // Only the version that was exported gets the mark, never an edit made since.
                    if var next = projects.first(where: { $0.id == id }), next == project { next.exported = .now; save(next) }
                    note { $0.saved += 1 }
                } catch { if !Task.isCancelled { note { $0.failed.append(project.title) } } }
            }
            if !Task.isCancelled { note { $0.finished = true } }
        }
    }

    func closeSaving() { savingTask?.cancel(); saving = nil }

    // MARK: Several at once

    struct Job: Identifiable { let id = UUID(); let load: Load; var problem: String? }
    private(set) var queue: [Job] = []
    private var working: Task<Void, Never>?
    var isWorking: Bool { working != nil }
    var currentJob: UUID? { isWorking ? queue.first { $0.problem == nil }?.id : nil }

    func enqueue(_ loads: [Load]) {
        queue += loads.map { Job(load: $0) }
        guard working == nil else { return }
        working = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            while let job = queue.first(where: { $0.problem == nil }), !Task.isCancelled {
                do {
                    _ = try await add(job.load)
                    queue.removeAll { $0.id == job.id }
                } catch {
                    guard !Task.isCancelled, let index = queue.firstIndex(where: { $0.id == job.id }) else { break }
                    queue[index].problem = Self.explain(error)
                }
            }
            UIApplication.shared.isIdleTimerDisabled = false
            working = nil
        }
    }

    func stopQueue() { working?.cancel(); queue = [] }
    func dismiss(_ job: Job) { queue.removeAll { $0.id == job.id && $0.problem != nil } }

    static func explain(_ error: Error) -> String {
        (error as? MediaError)?.errorDescription ?? "CapAI couldn't open this video. Check that it plays in Photos, then try again."
    }

    private static func asset(_ url: URL) -> AVURLAsset { AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]) }

    private func analyze(_ url: URL, info: SourceInfo) async throws -> (clip: Clip, take: Take, heard: Bool?) {
        let asset = Self.asset(url)
        stage = .listening
        var clip = Clip(file: "", info: info)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        if audio.isEmpty { return (clip, Take.silent(info.duration), nil) }
        let language = UserDefaults.standard.string(forKey: "speechLanguage") ?? "en-US"
        let count = Int(ceil(info.duration / 300))
        var take = Take(words: [], duration: 0)
        var available = true, fillers = true
        for index in 0..<count {
            try Task.checkCancellation()
            let offset = Double(index) * 300
            let duration = min(300, info.duration - offset)
            stage = count > 1 ? .part(index + 1, count) : .reading
            let section = try await Media.section(asset, offset: offset, duration: duration, language: language) { done in
                Task { @MainActor in
                    guard self.stage != nil else { return }
                    self.stage = done < 1 ? .downloading(done) : .part(index + 1, count)
                }
            }
            take.append(section.take)
            available = available && section.recognized
            fillers = fillers && section.fillers
        }
        stage = .looking
        await Sight.look(asset, clip: &clip, take: &take)
        try Task.checkCancellation()
        return (clip, take, available ? fillers : nil)
    }
}
