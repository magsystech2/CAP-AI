import Foundation

public struct Caption: Equatable, Sendable {
    public struct Part: Equatable, Sendable { public var id: Int; public var text: String; public var start: Double; public var end: Double }
    public var parts: [Part]
    public var start: Double { parts[0].start }
    public var end: Double
}

extension Project {
    /// Short phrases on the cut's own clock, made only from words that play.
    public func captions(_ plan: CutPlan) -> [Caption] {
        let kept = Set(zip(take.words, take.kept(edits)).filter(\.1).map(\.0.id))
        var out: [Caption] = []
        var parts: [Caption.Part] = []
        func flush() {
            if let last = parts.last { out.append(Caption(parts: parts, end: last.end)) }
            parts = []
        }
        for scene in scenes {
            for word in take.words(in: scene) {
                guard word.kind == .word else { if word.kind == .sound || word.length >= 0.5 { flush() }; continue }
                guard kept.contains(word.id), let shown = plan.shown(word) else { continue }
                let text = edits.text(word).trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                let letters = parts.reduce(0) { $0 + $1.text.count + 1 }
                if parts.count >= look.perLine || (letters > 0 && letters + text.count > 28) { flush() }
                parts.append(.init(id: word.id, text: look.capitals ? text.uppercased() : text, start: shown.start, end: shown.end))
                if text.last.map({ ".!?".contains($0) }) == true { flush() }
            }
            flush()
        }
        // Hold each phrase until the next when the gap is short, so captions do not flicker.
        for index in out.indices.dropLast() where out[index + 1].start - out[index].end < 0.5 {
            out[index].end = out[index + 1].start
        }
        return out.filter { $0.end > $0.start }
    }
}
