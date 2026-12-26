import Testing
@testable import KeelCore

@Test func editsAreSaidInWords() {
    let words = "one two three four five six".split(separator: " ").enumerated().map { Word(id: $0, text: String($1), start: Double($0), end: Double($0) + 1) }
        + [Word(id: 6, text: "", start: 6, end: 8, auto: .pause, kind: .pause)]
    let all = Set(0...6)
    #expect(EditNews.text(words, had: all, kept: all.subtracting([1]), before: 8, after: 7.6) == "Cut “two” from the video. 0.4 seconds shorter")
    #expect(EditNews.text(words, had: all.subtracting([1]), kept: all, before: 7, after: 8) == "Put back “two”. 1 second longer")
    #expect(EditNews.text(words, had: all, kept: [5], before: 8, after: 1) == "Cut 5 words and 1 pause from the video. 7 seconds shorter")
    #expect(EditNews.text(words, had: [0, 1], kept: [0, 2], before: 2, after: 2) == "Cut “two” from the video. Put back “three”")
    #expect(EditNews.text(words, had: all, kept: all, before: 8, after: 8) == nil)
}
