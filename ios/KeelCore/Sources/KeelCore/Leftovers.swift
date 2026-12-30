import AVFoundation

/// What earlier launches left in the temporary folder: copies of picked photos and videos, and previews that were ready when LineCut closed.
/// The system clears that folder only now and then, so without this they add up.
public struct Leftovers: Sendable {
    private let copies: [URL]
    private let films: [URL]
    private static let film = "take-"

    /// Made before this launch writes anything there, so everything it finds is old.
    public init(in folder: URL = .temporaryDirectory) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        copies = files.filter { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
        films = files.filter { $0.lastPathComponent.hasPrefix(Self.film) }
    }

    /// Where the camera writes. The name tells a film that was cut short from a copy of something.
    public static func newFilm(in folder: URL = .temporaryDirectory) -> URL { folder.appending(path: "\(film)\(UUID().uuidString).mov") }

    public func removeCopies() { for copy in copies { try? FileManager.default.removeItem(at: copy) } }

    /// Puts what was being filmed when LineCut closed on the shelf, as far as it was written. Nothing else has these pictures.
    /// True when there was any.
    public func rescueFilms(to shelf: RecordingShelf) async -> Bool {
        var rescued = false
        for film in films {
            do {
                let asset = AVURLAsset(url: film)
                guard try await asset.load(.duration).seconds > 0.2, try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw AVError(.fileFailedToParse) }
                let filmed = try? film.resourceValues(forKeys: [.creationDateKey]).creationDate
                var take = shelf.start()
                try take.add(film, brief: "")
                // So LineCut says when it was filmed, not when it was found.
                if let filmed { try? FileManager.default.setAttributes([.creationDate: filmed], ofItemAtPath: take.folder.path) }
                rescued = true
            } catch let error as AVError where [.fileFailedToParse, .fileFormatNotRecognized].contains(error.code) {
                // There is no film in it. After any other trouble it stays, for the next launch.
                try? FileManager.default.removeItem(at: film)
            } catch {}
        }
        return rescued
    }
}
