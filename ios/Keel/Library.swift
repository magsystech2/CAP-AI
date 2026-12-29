import AVFoundation
import KeelCore
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video handed over by Photos, copied somewhere LineCut can keep it.
struct PickedVideo: Transferable {
    let url: URL
    let displayName: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let name = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(name)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy, displayName: received.file.lastPathComponent)
        }
    }
}

/// Photos didn't hand over what someone picked, most often because it is still in iCloud.
struct PickTrouble: LocalizedError {
    var errorDescription: String? { Self.why(1, self) }

    /// What went wrong and what to do about it, for this many picks.
    static func why(_ count: Int, _ error: (any Error)?) -> String {
        let it = count == 1 ? "it" : "them"
        if let error, error.isOutOfSpace { return "Your \(thisDevice) is full. Free up some space, then try again." }
        guard error is PickTrouble else { return "LineCut can't read \(it). Check that \(count == 1 ? "it opens" : "they open") in Photos, then try again." }
        // Photos stops downloading long before a disk is really full.
        let room = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let room, room < (onMac ? 10 : 3) * 1_000_000_000 {
            return "Your \(thisDevice) has only \(room.formatted(.byteCount(style: .file))) free, too little for Photos to download \(it) from iCloud. Free up some space, then try again."
        }
        return "Photos couldn't hand \(it) over. If \(count == 1 ? "it's" : "they're") in iCloud, check your internet connection, then try again."
    }
}

extension PhotosPickerItem {
    /// What was picked. When Photos can't hand it over, the error says why.
    func handed<T: Transferable>(_ type: T.Type) async throws -> T {
        do { if let it = try await loadTransferable(type: type) { return it } }
        catch where Task.isCancelled || error.isOutOfSpace { throw error }
        catch {}
        throw PickTrouble()
    }
}

/// Says that some of what was picked isn't there, and why, where it can't be missed.
struct PickNotice: View {
    let count: Int
    let error: (any Error)?
    static func title(_ count: Int) -> String { "\(count) couldn't be opened" }
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.title(count)).font(.callout.weight(.semibold))
                Text(PickTrouble.why(count, error)).font(.subheadline)
            }
            .foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.brass) }
            .padding(.vertical, 4).accessibilityElement(children: .combine)
    }
}

extension PickedVideo {
    static func load(_ item: PhotosPickerItem) -> Library.Load {
        {
            if item.isPhoto {
                let photo = try await item.handed(PickedPhoto.self)
                defer { try? FileManager.default.removeItem(at: photo.url) }
                return try await Task.detached {
                    guard let picture = Still.picture(photo.url) else { throw MediaError.unreadable }
                    let film = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
                    do { _ = try await Still.film(picture, to: film) } catch { try? FileManager.default.removeItem(at: film); throw error }
                    return film
                }.value
            }
            return try await item.handed(PickedVideo.self).url
        }
    }
}

/// Copies a file the person chose in Files, keeping its type.
/// Videos opened from Finder or Files that LineCut hasn't started on yet.
/// SwiftUI's onOpenURL passes on only one of a group, so the window's delegate collects them.
@MainActor @Observable final class OpenedFiles {
    static let shared = OpenedFiles()
    var urls: [URL] = []

    private func add(_ contexts: Set<UIOpenURLContext>) {
        let new = contexts.map(\.url).filter { $0.isFileURL && !urls.contains($0) }
        urls += new.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    final class Delegate: UIResponder, UIApplicationDelegate {
        /// The system's own document items can't open anything here.
        override func buildMenu(with builder: any UIMenuBuilder) {
            super.buildMenu(with: builder)
            guard builder.system == .main else { return }
            for menu in [UIMenu.Identifier.open, .openRecent, .document] { builder.remove(menu: menu) }
        }
        func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
            let setup = UISceneConfiguration(name: nil, sessionRole: session.role)
            setup.delegateClass = Window.self
            return setup
        }
    }

    final class Window: NSObject, UIWindowSceneDelegate {
        func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) { OpenedFiles.shared.add(options.urlContexts) }
        func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) { OpenedFiles.shared.add(contexts) }
    }
}

func copyIn(_ url: URL, to folder: URL) throws -> URL {
    let open = url.startAccessingSecurityScopedResource()
    defer { if open { url.stopAccessingSecurityScopedResource() } }
    let copy = folder.appending(path: "\(UUID().uuidString).\(url.pathExtension)")
    try FileManager.default.copyItem(at: url, to: copy)
    return copy
}

@MainActor @Observable
final class Library {
    /// What leaving the open project would cut short.
    enum Unfinished { case adding, recording }
    var unfinished: Unfinished?
    /// Where the person wants to go once they've said what happens to it.
    var leaving: (() -> Void)?
    /// Goes on at once, or after asking.
    func leave(_ next: @escaping () -> Void) { if unfinished == nil { next() } else { leaving = next } }

    enum Stage: Equatable {
        case copying, listening, downloading(Double), reading, looking, part(Int, Int), making(Int, Int)
        var title: String {
            switch self {
            case .copying: "Copying your video"
            case .listening: "Finding the pauses"
            case .downloading: "Getting Apple's speech model"
            case .reading: "Reading the words"
            case .part(let i, let n): "Reading section \(i) of \(n)"
            case .looking: "Looking for product shots"
            case .making(let i, let n): "Placing \(i) of \(n)"
            }
        }
        var detail: String {
            switch self {
            case .copying: onMac ? "The original stays as it is." : "The original in Photos stays as it is."
            case .listening, .reading, .looking, .part, .making: "This happens on your \(thisDevice). Nothing is uploaded."
            case .downloading(let done): "\(Int(done * 100))%. This is only needed once."
            }
        }
    }

    private(set) var projects: [Project] = []
    private(set) var stage: Stage?
    private let root = URL.applicationSupportDirectory.appending(path: "Projects")

    private(set) var unsaved: Set<UUID> = []
    var storageNotice: String?
    /// Room kept free for the newest edits, because a full device can't even keep a small file.
    private let reserve = StorageReserve(.applicationSupportDirectory.appending(path: "reserve"))
    private func keepRoom() { Task.detached(priority: .background) { [reserve] in reserve.hold() } }

    init() {
        // A single export stays available for ShareLink until the next export or launch.
        ProjectStore.removeAllExports()
        let leftovers = Leftovers()
        Task.detached(priority: .background) { leftovers.removeCopies() }
        findRecordings()
        Task { if await leftovers.rescueFilms(to: shelf) { findRecordings() } }
        findQueue()
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            var recovered = 0, unavailable = 0
            for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
                let store = ProjectStore(folder: folder)
                if store.isUnfinished { try? FileManager.default.removeItem(at: folder); continue }
                do {
                    let result = try store.load()
                    projects.append(result.project)
                    if !result.recovered { store.removeUnusedLayers() }
                    if result.recovered { recovered += 1; try? store.repair(with: result.project) }
                } catch { if !store.isEmpty { unavailable += 1 } }
            }
            projects.sort { $0.created > $1.created }
            var notices: [String] = []
            if recovered > 0 { notices.append("Recovered \(recovered) \(recovered == 1 ? "cut" : "cuts") from backup. The latest change may be missing.") }
            if unavailable > 0 { notices.append("Couldn't open \(unavailable) \(unavailable == 1 ? "cut" : "cuts"). The files were left in place.") }
            if !notices.isEmpty { storageNotice = notices.joined(separator: " ") }
        } catch { storageNotice = "Couldn't open your cuts. Check your storage, then reopen LineCut." }
        keepRoom()
    }

    // MARK: Filmed takes

    let shelf = RecordingShelf(root: .applicationSupportDirectory.appending(path: "Recordings"))
    /// Takes that were filmed but aren't in a project yet.
    private(set) var recordings: [Recording] = []
    func findRecordings() { recordings = shelf.waiting() }
    func remove(_ recording: Recording) { shelf.remove(recording); findRecordings() }

    /// Moves a waiting take to Photos. It only leaves LineCut once Photos has all of it.
    func saveToPhotos(_ recording: Recording) async {
        for film in recording.urls {
            let result = await addToPhotos(film)
            guard result == .saved else {
                storageNotice = "Couldn't save the take to Photos. It's still in LineCut. " + (result == .notAllowed ? "Check Photos access in Settings." : "Free up space, then try again.")
                return
            }
        }
        remove(recording)
    }

    /// How much room each project takes, media and all.
    func sizes() async -> [UUID: Int64] {
        let folders = projects.map { ($0.id, folder($0)) }
        return await Task.detached {
            var result: [UUID: Int64] = [:]
            for (id, url) in folders {
                let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])
                result[id] = files?.reduce(Int64(0)) { sum, file in sum + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            }
            return result
        }.value
    }

    func folder(_ project: Project) -> URL { root.appending(path: project.id.uuidString) }
    /// When its file was last written.
    func edited(_ project: Project) -> Date {
        (try? folder(project).appending(path: "project.json").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? project.created
    }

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
            do { try store(project).save(project) } catch {
                // The room kept for this moment is given up, and then it goes in.
                guard reserve.release() else { throw error }
                try store(project).save(project)
                storageNotice = "Your \(thisDevice) is almost full. Your changes are saved, but free up some space before you go on."
            }
            unsaved.remove(project.id)
        } catch { unsaved.insert(project.id) }
    }

    /// Also when the person leaves or comes back, which is when space has often been made.
    func retrySaves() {
        for project in projects.filter({ unsaved.contains($0.id) }) { save(project) }
        if unsaved.isEmpty { keepRoom() }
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

    /// The newest project that began with the person's usual captions and pauses, so the editor can say so once.
    var startedUsual: UUID?
    /// Asks Home for another video once the editor has closed.
    var wantsAnother = false
    /// Asks Home to open a video whose cuts nobody has looked at yet.
    var wantsReview: UUID?

    func add(_ load: @escaping Load, brief: String = "", joining: [Load] = [], manual: Bool = false, plain: Bool = false) async throws -> Project {
        stage = .copying
        defer { stage = nil }
        let url = try await load()
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try await Media.info(Self.asset(url))
        let read = plain ? await glance(url, info: info) : try await analyze(url, info: info)
        let title = Project.plainName + Date.now.formatted(.dateTime.month().day().hour().minute())
        var clip = read.clip
        clip.file = "clip-\(UUID().uuidString).\(url.pathExtension)"
        var project = Project(title: title, clip: clip, take: read.take, hasTranscript: read.heard != nil, hearsFillers: read.heard ?? false)
        if plain { project.deferredSpeech = true }
        project.brief = brief
        project.review = SeenCuts()
        if let name = project.openingWords { project.title = name }
        try FileManager.default.createDirectory(at: folder(project), withIntermediateDirectories: true)
        // Keep the project private until every clip has been copied and analyzed.
        var committed = false
        let store = ProjectStore(folder: folder(project))
        // Closing LineCut, or a save that fails, must not leave a copy behind that no project can open.
        store.markUnfinished()
        defer { if !committed { try? FileManager.default.removeItem(at: folder(project)) } }
        let generator = AVAssetImageGenerator(asset: Self.asset(url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        if let image = try? await generator.image(at: CMTime(seconds: min(1, info.duration / 2), preferredTimescale: 600)).image {
            try? UIImage(cgImage: image).jpegData(compressionQuality: 0.8)?.write(to: poster(project))
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: url, to: source(project))
        for (index, next) in joining.enumerated() {
            try Task.checkCancellation()
            joiningIndex = index + 2
            let item = try await self.read(next, for: project)
            project.add(item.clip, item.take, heard: item.heard)
        }
        try Task.checkCancellation()
        if manual { project.keepEverything() }
        if let usual = Usual.saved, Usual.isOn {
            usual.apply(to: &project)
            if !usual.isStandard { startedUsual = project.id }
        }
        // A chosen brand wins over the usual style. Manual edit doesn't get its shape or color.
        if !plain {
            let destination = folder(project)
            do { try CreatorDefaults.apply(to: &project, folder: destination) }
            catch { storageNotice = "Imported with the saved style but couldn’t copy the logo." }
        }
        committed = true
        save(project)
        if !unsaved.contains(project.id) { store.markFinished() }
        return project
    }

    /// Fills a template with photos and videos. The result is a project like any other.
    func make(_ order: TemplateOrder) async throws -> Project {
        stage = .copying
        defer { stage = nil; for item in order.items { item.remove() } }
        let id = UUID()
        let home = root.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var committed = false
        let store = ProjectStore(folder: home)
        store.markUnfinished()
        defer { if !committed { try? FileManager.default.removeItem(at: home) } }
        var project = try await Self.assemble(order, in: home, preview: false) { index, count in
            self.stage = .making(index, count)
        }
        project.id = id
        if let title = order.title { project.title = title }
        let plan = project.plan
        if let video = try? await CutVideo.build(project, plan: plan, folder: home, painter: CaptionPainter(project, plan: plan, folder: home), finish: project.finish, shortSide: 360),
           let image = try? await video.frame(at: 0.7, within: 0.1) {
            try? UIImage(cgImage: image).jpegData(compressionQuality: 0.8)?.write(to: poster(project))
        }
        try Task.checkCancellation()
        committed = true
        save(project)
        if !unsaved.contains(project.id) { store.markFinished() }
        return project
    }

    /// Build the same timed composition for the preview and the saved project.
    static func assemble(_ order: TemplateOrder, in home: URL, preview: Bool,
                         progress: (Int, Int) -> Void = { _, _ in }) async throws -> Project {
        let places = order.template.pictures(order.texts), spots = order.template.room(order.texts), beat = order.tune?.beat, length = order.template.filmLength(order.texts, beat: beat), deep = order.template.isDeep, items = Array(order.items.prefix(spots))
        guard !items.isEmpty else { throw MediaError.unreadable }
        var ready: [Template.Media] = []
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            progress(index + 1, items.count)
            let file = "clip-\(UUID().uuidString).\(item.isPhoto ? "mp4" : item.url.pathExtension)", place = home.appending(path: file)
            if item.isPhoto {
                let render = Task.detached {
                    guard let picture = Still.picture(item.url) else { throw MediaError.unreadable }
                    try Task.checkCancellation()
                    // Portrait photos, and most photos of people and pets, know how near everything is.
                    let depth = deep ? PhotoDepth.read(item.original ?? item.url) : nil
                    let info = try await Still.film(picture, to: place, length: length, depth: depth)
                    try Task.checkCancellation()
                    return Template.Media(file: file, info: info, focus: Still.faces(picture))
                }
                let media = try await withTaskCancellationHandler {
                    try await render.value
                } onCancel: { render.cancel() }
                ready.append(media)
            } else {
                if preview {
                    // Both URLs are temporary and local. Keep ownership with the picker.
                    do { try FileManager.default.linkItem(at: item.url, to: place) }
                    catch { try FileManager.default.copyItem(at: item.url, to: place) }
                } else { try FileManager.default.moveItem(at: item.url, to: place) }
                let asset = Self.asset(place), maker = AVAssetImageGenerator(asset: asset)
                let info = try await Media.info(asset)
                maker.appliesPreferredTrackTransform = true
                maker.maximumSize = CGSize(width: 480, height: 480)
                let middle = try? await maker.image(at: CMTime(seconds: info.duration / 2, preferredTimescale: 600)).image
                ready.append(Template.Media(file: file, info: info, focus: middle.flatMap(Still.faces)))
            }
        }
        // Fewer than the design has places for: they come round again.
        guard var project = order.template.make(order.texts, media: places.map { ready[$0 % ready.count] }, sound: order.sound, wide: order.wide, beat: beat) else { throw MediaError.unreadable }
        if order.grain { project.finish.grain = true }
        if order.light { project.finish.light = true }
        // Under the sound of the videos when that stays, else on its own.
        if let tune = order.tune { try tune.add(to: &project, in: home, volume: order.sound ? 0.3 : 1) }
        try Task.checkCancellation()
        return project
    }

    /// Reads another video and hands it back, ready to join the end of a project.
    func read(_ load: @escaping Load, for project: Project) async throws -> (clip: Clip, take: Take, heard: Bool?) {
        stage = .copying
        defer { stage = nil }
        let url = try await load()
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try await Media.info(Self.asset(url))
        guard project.hasRoom(for: info) else { throw MediaError.tooLongTogether }
        let read = project.deferredSpeech == true ? await glance(url, info: info) : try await analyze(url, info: info)
        var clip = read.clip
        clip.file = "clip-\(UUID().uuidString).\(url.pathExtension)"
        try FileManager.default.moveItem(at: url, to: folder(project).appending(path: clip.file))
        return (clip, read.take, read.heard)
    }

    typealias Read = (clip: Clip, take: Take, heard: Bool?)

    /// Reads the words of every clip, for the first time or again. The project is left alone.
    func readAgain(_ project: Project) async throws -> [Read] {
        defer { stage = nil }
        var reads: [Read] = []
        for clip in project.clips {
            var read = try await analyze(folder(project).appending(path: clip.file), info: clip.info)
            read.clip.file = clip.file
            reads.append(read)
        }
        return reads
    }

    /// Reads only the stretches whose words couldn't be read. The ones that still can't be are left out.
    func readMissing(_ project: Project) async throws -> [(span: Span, take: Take)] {
        defer { stage = nil }
        var reads: [(span: Span, take: Take)] = []
        for span in project.take.unread ?? [] {
            guard let clip = project.clips.last(where: { $0.start <= span.start + 0.001 }) else { continue }
            let reading = try await listen(to: Self.asset(folder(project).appending(path: clip.file)), from: span.start - clip.start, for: span.length)
            if reading.recognized { reads.append((span, reading.take)) }
        }
        return reads
    }

    func rename(_ project: Project, _ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var next = project
        next.title = title
        save(next)
    }

    @discardableResult
    func duplicate(_ project: Project, title: String? = nil) -> Bool {
        var copy = project
        (copy.id, copy.created, copy.exported, copy.title) = (UUID(), .now, nil, title ?? project.title + " copy")
        let destination = folder(copy)
        do {
            let files = try FileManager.default.contentsOfDirectory(at: folder(project), includingPropertiesForKeys: nil)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            for file in files where !ProjectStore.manifests.contains(file.lastPathComponent) {
                try FileManager.default.copyItem(at: file, to: destination.appending(path: file.lastPathComponent))
            }
            // Only a copy that is really on disk counts as made.
            try ProjectStore(folder: destination).save(copy)
            projects.insert(copy, at: 0)
            return true
        } catch {
            try? FileManager.default.removeItem(at: destination)
            storageNotice = "Couldn't duplicate \(project.title). Check your storage."
            return false
        }
    }

    // MARK: Export

    /// The finished video each open cut keeps for sharing. Its next export replaces it, so they don't pile up,
    /// and an export in another window leaves it alone.
    private var kept: [UUID: URL] = [:]
    /// Finished videos whose cut was closed. The next export clears them.
    private var loose: [URL] = []

    func letGo(_ owner: UUID) { if let url = kept.removeValue(forKey: owner) { loose.append(url) } }

    func export(_ project: Project, for owner: UUID? = nil, shortSide: Double, toPhotos: Bool = true, onProgress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> (URL, inPhotos: InPhotos) {
        guard !project.needsReview else { throw MediaError.exportFailed("Review its cuts first.") }
        let folder = folder(project), plan = project.plan
        let video = try await CutVideo.build(project, plan: plan, folder: folder, painter: CaptionPainter(project, plan: plan, folder: folder),
                                             finish: project.finish, sounds: project.sounds, shortSide: shortSide)
        try Task.checkCancellation()
        loose.forEach(ProjectStore.removeExport)
        loose = []
        if let owner, let old = kept.removeValue(forKey: owner) { ProjectStore.removeExport(old) }
        let url = try ProjectStore.exportURL()
        if let owner { kept[owner] = url }
        do {
            try await Away.finish("export") { try await video.export(to: url) { done in Task { @MainActor in onProgress(done) } } }
            try Task.checkCancellation()
            let inPhotos = toPhotos ? await addToPhotos(url) : .notTried
            // Stopped before Photos had it: nothing was saved. Afterwards it is there, so it counts.
            if inPhotos != .saved { try Task.checkCancellation() }
            return (url, inPhotos)
        } catch {
            ProjectStore.removeExport(url)
            if let owner, kept[owner] == url { kept[owner] = nil }
            throw error
        }
    }

    /// What became of a video or a picture on its way to Photos. Only one of these can be put right in Settings.
    enum InPhotos { case saved, notTried, notAllowed, failed }

    func addToPhotos(_ url: URL, isPicture: Bool = false) async -> InPhotos {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard !Task.isCancelled else { return .notTried }
        guard status == .authorized || status == .limited else { return .notAllowed }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = isPicture ? PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url) : PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return .saved
        } catch { return .failed }
    }

    /// Stopping came too late, and Photos has the video. Without a word the person would save it again and have it twice.
    func savedAnyway(_ project: Project) {
        // Only the version that was saved gets the mark, never an edit made since.
        if var next = projects.first(where: { $0.id == project.id }), next == project { next.exported = .now; save(next) }
        savedWell(project.id)
        storageNotice = "“\(project.title)” was already in Photos when you stopped."
        Spoken.say("It was already saved to Photos")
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
        /// Not saved, because their cuts haven't been reviewed.
        var waiting: [UUID] = []
    }
    private(set) var saving: Saving?
    private var savingTask: Task<Void, Never>?

    func exportAll(_ chosen: [UUID]) {
        let waiting = chosen.filter { id in projects.first { $0.id == id }?.needsReview == true }
        let ids = chosen.filter { !waiting.contains($0) }
        var run = Saving(count: ids.count)
        (run.waiting, run.finished) = (waiting, ids.isEmpty)
        saving = run
        guard !ids.isEmpty else { return }
        if ids.count > 1 { Notices.ask() }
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
                    if Task.isCancelled { if inPhotos == .saved { savedAnyway(project) }; break }
                    guard inPhotos == .saved else {
                        saveWentWrong()
                        // Without permission the others can't go in either. One that didn't fit says nothing about the rest.
                        if inPhotos == .notAllowed { note { $0.blocked = true }; break }
                        note { $0.failed.append(project.title) }
                        continue
                    }
                    // Only the version that was exported gets the mark, never an edit made since.
                    if var next = projects.first(where: { $0.id == id }), next == project { next.exported = .now; save(next) }
                    savedWell(id)
                    note { $0.saved += 1 }
                } catch { if !Task.isCancelled { saveWentWrong(); note { $0.failed.append(project.title) } } }
            }
            if !Task.isCancelled {
                note { $0.finished = true }
                if let saving, saving.id == run.id, !saving.blocked, saving.saved > 0 { Notices.post("\(saving.saved) of \(saving.count) saved to Photos", "Open LineCut to see how it went.") }
                if let saving, saving.id == run.id, !saving.blocked { Spoken.say("\(saving.saved) of \(saving.count) saved to Photos" + (waiting.isEmpty ? "" : ". \(waiting.count) still to review")) }
            }
        }
    }

    func closeSaving() {
        savingTask?.cancel()
        let done = saving?.finished == true
        saving = nil
        if done { pauseForReview() }
    }

    // MARK: Asking for a review

    private static let reviewKey = "reviewAsk"
    @ObservationIgnored private var reviewAsk = UserDefaults.standard.data(forKey: reviewKey).flatMap { try? JSONDecoder().decode(ReviewAsk.self, from: $0) } ?? ReviewAsk() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(reviewAsk), forKey: Self.reviewKey) }
    }
    /// A video has saved, and its page is still open.
    @ObservationIgnored private var justSaved = false
    /// Goes up at a good moment to ask. The page then checks nothing else is going on.
    private(set) var reviewMoment = 0
    var reviewIsDue: Bool { reviewAsk.isDue() }

    func savedWell(_ project: UUID) { reviewAsk.savedWell(project); justSaved = true }
    func saveWentWrong() { reviewAsk.wentWrong(); justSaved = false }
    func didAskForReview() { reviewAsk.didAsk() }

    /// The page about a finished save has closed.
    func pauseForReview() {
        if justSaved, reviewIsDue { reviewMoment += 1 }
        justSaved = false
    }

    // MARK: Several at once

    struct Job: Identifiable {
        var id = UUID()
        let name: String
        var loads: [Load]
        var manual = false
        var plain = false
        var problem: String?
        /// Names of its videos in the shelf. Nil until they are all there.
        var files: [String]?
    }
    private(set) var queue: [Job] = []
    private var working: Task<Void, Never>?
    private(set) var currentJob: UUID?
    private(set) var joiningIndex = 1
    var isWorking: Bool { working != nil }
    /// Videos left over from when LineCut was closed. They wait until the person says to carry on.
    private(set) var isPaused = false
    private let waitingShelf = QueueShelf()
    private var shelving: [UUID: Task<Void, Never>] = [:]
    private var finishedJobs = 0
    /// Cuts Multi made that nobody has looked at yet.
    var newCuts = 0

    func enqueue(_ items: [(String, Load)], combine: Bool, manual: Bool = false, plain: Bool = false) {
        guard !items.isEmpty else { return }
        if items.count > 1 { Notices.ask() }
        if combine {
            queue.append(Job(name: "Combined cut", loads: items.map { $0.1 }, manual: manual, plain: plain))
        } else {
            queue += items.map { Job(name: $0.0, loads: [$0.1], manual: manual, plain: plain) }
        }
        isPaused = false
        advance()
        // The rest go on the shelf one at a time, so quitting doesn't lose them.
        Task { for job in queue where job.files == nil { await keep(job.id) } }
    }

    /// Copies a waiting job's videos to the shelf. Without room or a readable video it stays as it was, and lasts until LineCut closes.
    private func keep(_ id: UUID) async {
        if let going = shelving[id] { return await going.value }
        guard let job = queue.first(where: { $0.id == id }), job.files == nil else { return }
        let task = Task {
            var files: [String] = []
            for load in job.loads {
                guard queue.contains(where: { $0.id == id }), !Task.isCancelled, let url = try? await load() else { break }
                guard let name = await waitingShelf.put(url) else { break }
                files.append(name)
            }
            if files.count == job.loads.count, let at = queue.firstIndex(where: { $0.id == id }) {
                queue[at].files = files
                queue[at].loads = files.map(waitingShelf.load)
                remember()
            } else { waitingShelf.remove(files) }
            shelving[id] = nil
        }
        shelving[id] = task
        await task.value
    }

    private func remember() {
        waitingShelf.save(queue.compactMap { job in job.files.map { QueueShelf.Entry(id: job.id, name: job.name, files: $0, manual: job.manual, plain: job.plain) } })
    }

    private func findQueue() {
        queue = waitingShelf.open().map { Job(id: $0.id, name: $0.name, loads: $0.files.map(waitingShelf.load), manual: $0.manual, plain: $0.plain, files: $0.files) }
        isPaused = !queue.isEmpty
    }

    func carryOn() { isPaused = false; Notices.ask(); advance() }

    private func remove(_ id: UUID) {
        guard let at = queue.firstIndex(where: { $0.id == id }) else { return }
        shelving[id]?.cancel()
        let files = queue.remove(at: at).files
        remember()
        if let files { waitingShelf.remove(files) }
    }

    private func advance() {
        guard working == nil, !isPaused else { return }
        guard let next = queue.first(where: { $0.problem == nil })?.id else {
            if finishedJobs > 0 {
                let news = finishedJobs == 1 ? "Your video is cut" : "Your \(finishedJobs) videos are cut"
                Notices.post(news, "Open LineCut to look at the cuts.")
                Spoken.say(news)
                newCuts += finishedJobs
            }
            finishedJobs = 0
            return
        }
        currentJob = next
        joiningIndex = 1
        working = Task {
            let wasDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = wasDisabled
                working = nil
                currentJob = nil
                advance()
            }
            await keep(next)
            guard !Task.isCancelled, let job = queue.first(where: { $0.id == next }) else { return }
            do {
                let project = try await add(job.loads[0], joining: Array(job.loads.dropFirst()), manual: job.manual, plain: job.plain)
                // The waiting copy only goes once a saved project has the video.
                if unsaved.contains(project.id) { delete(project); throw CocoaError(.fileWriteOutOfSpace) }
                finishedJobs += 1
                remove(job.id)
            } catch {
                if let i = queue.firstIndex(where: { $0.id == job.id }) {
                    queue[i].problem = (job.loads.count > 1 ? "Clip \(joiningIndex): " : "") + Self.explain(error)
                }
            }
        }
    }

    func retry(_ job: Job) {
        guard let i = queue.firstIndex(where: { $0.id == job.id }) else { return }
        queue[i].problem = nil
        isPaused = false
        advance()
    }

    func stopQueue() {
        working?.cancel()
        isPaused = false
        for job in queue { remove(job.id) }
    }
    func dismiss(_ job: Job) {
        if currentJob == job.id { working?.cancel() }
        remove(job.id)
        if queue.isEmpty { isPaused = false }
    }

    static func explain(_ error: Error) -> String {
        if error.isOutOfSpace { return "Your \(thisDevice) is full. Free up some space, then try again." }
        return (error as? MediaError)?.errorDescription ?? (error as? PickTrouble)?.errorDescription ?? "LineCut couldn't open this video. Check that it plays in Photos, then try again."
    }

    private static func asset(_ url: URL) -> AVURLAsset { AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]) }

    /// Opens a video without listening to it. One look finds a face, so zooms and crops still land on it.
    private func glance(_ url: URL, info: SourceInfo) async -> (clip: Clip, take: Take, heard: Bool?) {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 480, height: 480)
        var clip = Clip(file: "", info: info)
        if let image = try? await maker.image(at: CMTime(seconds: info.duration / 2, preferredTimescale: 600)).image,
           let face = await Task.detached(operation: { Still.faces(image) }).value { (clip.focusX, clip.focusY) = (face.x, face.y) }
        return (clip, .silent(info.duration), nil)
    }

    /// The reading whose progress is shown. A report that comes late must not speak for the next one.
    private var listening: UUID?
    private func listen(to asset: AVURLAsset, from start: Double = 0, for duration: Double) async throws -> Reading {
        let run = UUID()
        listening = run
        defer { if listening == run { listening = nil } }
        stage = .listening
        let language = UserDefaults.standard.string(forKey: "speechLanguage") ?? "en-US"
        // Leaving can stop the reader halfway, which looks like a video without words, or with some missing.
        return try await Away.finish("reading", isGood: { $0.recognized && $0.take.unread == nil }) { try await Media.read(asset, from: start, duration: duration, language: language) { number, total in
            await MainActor.run { if self.listening == run { self.stage = total > 1 ? .part(number, total) : .reading } }
        } onDownload: { done in
            Task { @MainActor in
                guard self.listening == run, self.stage != nil else { return }
                if done < 1 { self.stage = .downloading(done) } else if case .downloading = self.stage { self.stage = .reading }
            }
        } }
    }

    private func analyze(_ url: URL, info: SourceInfo) async throws -> (clip: Clip, take: Take, heard: Bool?) {
        let asset = Self.asset(url)
        let reading = try await listen(to: asset, for: info.duration)
        var clip = Clip(file: "", info: info), take = reading.take
        stage = .looking
        await Sight.look(asset, clip: &clip, take: &take)
        try Task.checkCancellation()
        return (clip, take, reading.recognized ? reading.hearsFillers : nil)
    }
}

/// Learned from finished videos, kept on this device.
enum Usual {
    static let key = "usualStyle.v1", onKey = "usualStyle.on"
    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var saved: UsualStyle? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(UsualStyle.self, from: $0) } }
    static func learn(from project: Project) {
        guard project.template == nil, isOn, let data = try? JSONEncoder().encode(UsualStyle(project)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
