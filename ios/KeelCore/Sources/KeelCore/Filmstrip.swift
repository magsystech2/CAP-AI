import Foundation

/// Which moments of a clip the timeline keeps a picture of.
public enum Filmstrip {
    /// Evenly spread and at least one, however short the clip is.
    public static func moments(in duration: Double) -> [Double] {
        guard duration > 0 else { return [] }
        let step = max(0.75, duration / 100)
        guard duration > step else { return [duration / 2] }
        return Array(stride(from: step / 2, to: duration, by: step))
    }

    /// The picture closest to a moment, from that moment's own clip. None while the clip's pictures are still being made.
    public static func nearest(_ times: [Double], to moment: Double, from start: Double, length: Double) -> Int? {
        times.indices.filter { times[$0] >= start && times[$0] < start + length }
            .min { abs(times[$0] - moment) < abs(times[$1] - moment) }
    }
}
