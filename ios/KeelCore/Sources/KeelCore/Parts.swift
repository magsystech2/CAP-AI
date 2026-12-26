@preconcurrency import AVFoundation

extension Media {
    /// Turns parts filmed one after another into one film, without encoding them again. A take in one piece lets LineCut
    /// notice a line repeated in a later part. Parts filmed at another size, turn or frame rate stay a film of their own.
    /// On success the parts it joined are removed, unless they are still needed.
    public static func join(_ parts: [URL], in folder: URL, removing: Bool = true) async throws -> [URL] {
        var groups: [[(url: URL, info: SourceInfo, turn: CGAffineTransform)]] = []
        for url in parts {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
            let part = (url: url, info: try await info(asset), turn: try await video.load(.preferredTransform))
            if let last = groups.last?.last, last.turn == part.turn, last.info.width == part.info.width, last.info.height == part.info.height,
               abs(last.info.fps - part.info.fps) < 2 { groups[groups.count - 1].append(part) } else { groups.append([part]) }
        }
        var films: [URL] = [], made: [URL] = []
        do {
            for group in groups {
                if group.count == 1 { films.append(group[0].url); continue }
                let whole = AVMutableComposition()
                guard let picture = whole.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                      let sound = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MediaError.unreadable }
                picture.preferredTransform = group[0].turn
                var at = CMTime.zero
                for part in group {
                    let asset = AVURLAsset(url: part.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                    guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
                    var range = try await video.load(.timeRange)
                    let voice = try await asset.loadTracks(withMediaType: .audio).first
                    // Picture and sound of a part end at the same moment, so the next part starts in step.
                    if let voice {
                        let heard = try await voice.load(.timeRange)
                        range = range.intersection(heard)
                    }
                    guard range.duration.seconds > 0 else { continue }
                    try picture.insertTimeRange(range, of: video, at: at)
                    if let voice { try sound.insertTimeRange(range, of: voice, at: at) }
                    at = at + range.duration
                }
                if sound.segments.isEmpty { whole.removeTrack(sound) }
                guard let export = AVAssetExportSession(asset: whole, presetName: AVAssetExportPresetPassthrough) else { throw MediaError.unreadable }
                let film = folder.appending(path: "film-\(UUID().uuidString).mov")
                made.append(film)
                try await export.export(to: film, as: .mov)
                films.append(film)
            }
        } catch {
            for url in made { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        for group in groups where removing && group.count > 1 { for part in group { try? FileManager.default.removeItem(at: part.url) } }
        return films
    }
}
