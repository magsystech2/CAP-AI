import Foundation
import Testing
@testable import KeelCore

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400
private func ready() -> ReviewAsk { var ask = ReviewAsk(); for _ in 0..<3 { ask.savedWell(UUID()) }; return ask }

@Test func aReviewIsAskedForAfterThreeDifferentVideos() {
    var ask = ReviewAsk(); let one = UUID()
    for _ in 0..<5 { ask.savedWell(one) }
    #expect(!ask.isDue(at: start))
    ask.savedWell(UUID()); #expect(!ask.isDue(at: start))
    ask.savedWell(UUID()); #expect(ask.isDue(at: start))
}

@Test func aReviewIsNotAskedForAgainForMonths() {
    var ask = ready(); ask.didAsk(at: start)
    #expect(!ask.isDue(at: start + 200 * day)) // needs three new videos too
    for _ in 0..<3 { ask.savedWell(UUID()) }
    #expect(!ask.isDue(at: start + 119 * day) && ask.isDue(at: start + 120 * day))
}

@Test func aReviewIsNotAskedForSoonAfterAProblem() {
    var ask = ready(); ask.wentWrong(at: start)
    #expect(!ask.isDue(at: start + 60) && ask.isDue(at: start + day))
}

@Test func theReviewMemorySurvivesARestart() throws {
    var ask = ready(); ask.didAsk(at: start); ask.wentWrong(at: start)
    #expect(try JSONDecoder().decode(ReviewAsk.self, from: JSONEncoder().encode(ask)) == ask)
}
