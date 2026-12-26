import Foundation

/// Says what an edit did, for someone who can't see the words change.
public enum EditNews {
    /// `had` and `kept` are the words in the video before and after. Nil when no word came or went.
    public static func text(_ words: [Word], had: Set<Int>, kept: Set<Int>, before: Double, after: Double, name: (Word) -> String = \.text) -> String? {
        var parts: [String] = []
        if let gone = list(words.filter { had.contains($0.id) && !kept.contains($0.id) }, name) { parts.append("Cut \(gone) from the video") }
        if let back = list(words.filter { !had.contains($0.id) && kept.contains($0.id) }, name) { parts.append("Put back \(back)") }
        guard !parts.isEmpty else { return nil }
        let tenths = Int(((after - before) * 10).rounded())
        if tenths != 0 {
            let size = Double(abs(tenths)) / 10
            parts.append("\(size.formatted(.number.precision(.fractionLength(0...1)))) \(size == 1 ? "second" : "seconds") \(tenths < 0 ? "shorter" : "longer")")
        }
        return parts.joined(separator: ". ")
    }

    /// Up to four words by name, more as a number.
    private static func list(_ changed: [Word], _ name: (Word) -> String) -> String? {
        let spoken = changed.filter { $0.kind == .word }, pauses = changed.count { $0.kind == .pause }, sounds = changed.count { $0.kind == .sound }
        var parts: [String] = []
        if !spoken.isEmpty { parts.append(spoken.count <= 4 ? "“\(spoken.map(name).joined(separator: " "))”" : "\(spoken.count) words") }
        if pauses > 0 { parts.append(pauses == 1 ? "1 pause" : "\(pauses) pauses") }
        if sounds > 0 { parts.append(sounds == 1 ? "1 sound" : "\(sounds) sounds") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }
}
