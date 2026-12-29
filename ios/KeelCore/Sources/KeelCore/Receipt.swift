import Foundation

/// What one automatic reason took out of the cut.
public struct Removed: Equatable, Sendable {
    public var reason: Reason
    public var count: Int
    public var seconds: Double

    /// "2 fillers"
    public var short: String { "\(count) \(reason.rawValue)\(count == 1 ? "" : "s")" }
    public var text: String { "\(short) (\(String(format: "%.1f", seconds))s)" }
}

extension Project {
    private func cut(for reason: Reason) -> [Word] {
        let gone = zip(take.words, take.kept(edits)).filter { $0.auto == reason && !$1 }.map(\.0), missed = insideOwnCuts
        return missed.isEmpty ? gone : gone.filter { !missed.contains($0.id) }
    }

    /// Pauses and fillers that went with a part the person took out. Brought back alone they would play as silence
    /// where that part was, or before the start and after the end the person chose.
    var insideOwnCuts: Set<Int> {
        let plays = Set(zip(take.words, take.kept(edits)).filter(\.1).map(\.0.id))
        var inside = Set<Int>(), run: [Word] = [], begun = false
        func close(ended: Bool) {
            // Nothing but a person cuts a word without a reason.
            let own = run.indices.filter { run[$0].kind != .pause && run[$0].auto == nil }
            if let first = own.first, let last = own.last { inside.formUnion((begun && ended ? run[first...last] : run[...]).map(\.id)) }
            (run, begun) = ([], true)
        }
        for word in scenes.flatMap({ take.words(in: $0) }) {
            if word.kind != .pause && word.auto == nil && plays.contains(word.id) { close(ended: true) } else { run.append(word) }
        }
        close(ended: false)
        return inside
    }

    /// Fillers, pauses and retakes that are out of the cut now. Words the person cut by hand have no reason, so they are not here.
    public var removed: [Removed] {
        [Reason.filler, .pause, .retake].compactMap { reason in
            let gone = cut(for: reason)
            guard !gone.isEmpty else { return nil }
            // A cut pause leaves a breath on each side.
            let air = reason == .pause ? 2 * edits.tightness.breath : 0
            // Several words make one retake, so those count once per scene.
            let count = reason == .retake ? scenes.filter { scene in gone.contains { $0.id >= scene.first && $0.id <= scene.last } }.count : gone.count
            return Removed(reason: reason, count: count, seconds: gone.reduce(0) { $0 + max(0, $1.length - air) })
        }
    }

    /// Brings back everything one reason cut, and nothing else.
    public mutating func putBack(_ reason: Reason) {
        for word in cut(for: reason) where !edits.locked.contains(word.id) { edits.keep[word.id] = true }
    }
}
