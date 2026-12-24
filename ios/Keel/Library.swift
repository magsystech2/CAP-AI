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
        case copying, listening, downloading(Double), reading, looking
        var title: String {
            switch self {
            case .copying: "Copying your video"
            case .listening: "Finding the pauses"
            case .downloading: "Getting Apple's speech model"
            case .reading: "Reading the words"
            case .looking: "Looking for product shots"
            }
        }
        var detail: String {
            switch self {
            case .copying: "The original in Photos stays as it is."
            case .listening, .reading, .looking: "This happens on your iPhone. Nothing is uploaded."
            case .downloading(let done): "\(Int(done * 100))%. This is only needed once."
            }
        }
    }

    private(set) var projects: [Project] = []
    private(set) var stage: Stage?
    private let root = URL.applicationSupportDirectory.appending(path: "Projects")

    init() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        projects = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: "project.json")) else { return nil }
            return try? JSONDecoder().decode(Project.self, from: data)
        }.sorted { $0.created > $1.created }
    }

    func folder(_ project: Project) -> URL { root.appending(path: project.id.uuidString) }
    func poster(_ project: Project) -> URL { folder(project).appending(path: "poster.jpg") }

    func save(_ project: Project) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) { projects[index] = project }
        else { projects.insert(project, at: 0) }
        try? JSONEncoder().encode(project).write(to: folder(project).appending(path: "project.json"), options: .atomic)
    }

    func delete(_ project: Project) {
        try? FileManager.default.removeItem(at: folder(project))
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
        var project = Project(title: title, clip: clip, take: read.take, hasTranscript: read.heard != nil, hearsFillers: read.heard?.hearsFillers ?? false)
        project.brief = brief
        if let name = project.openingWords { project.title = name }
        try FileManager.default.createDirectory(at: folder(project), withIntermediateDirectories: true)
        let generator = AVAssetImageGenerator(asset: Self.asset(url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        if let image = try? await generator.image(at: CMTime(seconds: min(1, info.duration / 2), preferredTimescale: 600)).image {
            try? UIImage(cgImage: image).jpegData(compressionQuality: 0.8)?.write(to: poster(project))
        }
        try FileManager.default.moveItem(at: url, to: source(project))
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
                next = Project(title: project.title, clip: fresh, take: read.take, hasTranscript: read.heard != nil, hearsFillers: read.heard?.hearsFillers ?? false)
            } else { next.add(fresh, read.take) }
        }
        (next.id, next.created, next.look, next.finish) = (project.id, project.created, project.look, project.finish)
        (next.overlays, next.sounds, next.brief, next.edits.tightness) = (project.overlays, project.sounds, project.brief, project.edits.tightness)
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
        do { try FileManager.default.copyItem(at: folder(project), to: folder(copy)); save(copy) }
        catch { try? FileManager.default.removeItem(at: folder(copy)) }
    }

    // MARK: Export

    func export(_ project: Project, shortSide: Double, onProgress: @escaping @MainActor (Double) -> Void) async throws -> (URL, inPhotos: Bool) {
        let folder = folder(project), plan = project.plan
        let video = try await CutVideo.build(project, plan: plan, folder: folder, painter: CaptionPainter(project, plan: plan, folder: folder),
                                             finish: project.finish, sounds: project.sounds, shortSide: shortSide)
        let url = FileManager.default.temporaryDirectory.appending(path: "CapAI cut.mp4")
        try await video.export(to: url) { done in Task { @MainActor in onProgress(done) } }
        return (url, await saveToPhotos(url))
    }

    private func saveToPhotos(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges { _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            return true
        } catch { return false }
    }

    struct Saving {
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
        saving = Saving(count: ids.count)
        savingTask = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            for (index, id) in ids.enumerated() {
                guard !Task.isCancelled, let project = projects.first(where: { $0.id == id }) else { continue }
                saving?.number = index + 1; saving?.progress = 0
                do {
                    let (_, inPhotos) = try await export(project, shortSide: 1080) { self.saving?.progress = $0 }
                    guard inPhotos else { saving?.blocked = true; break }
                    var next = project
                    next.exported = .now
                    save(next)
                    saving?.saved += 1
                } catch { if !Task.isCancelled { saving?.failed.append(project.title) } }
            }
            if !Task.isCancelled { saving?.finished = true }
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

    private func analyze(_ url: URL, info: SourceInfo) async throws -> (clip: Clip, take: Take, heard: Heard?) {
        let asset = Self.asset(url)
        stage = .listening
        let pcm = try await Media.pcm(asset, duration: info.duration)
        stage = .reading
        var heard: Heard?
        do {
            heard = try await Transcriber.words(pcm) { done in
                Task { @MainActor in
                    guard self.stage != nil else { return }
                    self.stage = done < 1 ? .downloading(done) : .reading
                }
            }
        } catch is CancellationError { throw CancellationError() } catch {
            print("Transcription failed, keeping pauses only: \(error)")
        }
        try Task.checkCancellation()
        let words = heard?.words ?? []
        stage = .looking
        let (clip, take) = await Task.detached {
            var clip = Clip(file: "", info: info)
            var take = WordTimes.take(raw: words, pcm: pcm, rate: Media.rate)
            await Sight.look(asset, clip: &clip, take: &take)
            return (clip, take)
        }.value
        try Task.checkCancellation()
        return (clip, take, heard)
    }
}
