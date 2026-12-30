import Foundation
import Testing
@testable import KeelCore

private var gregorian: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.locale = Locale(identifier: "en_US"); return c }
private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
    gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}
private func day(_ name: String, _ year: Int, _ month: Int, _ day: Int, _ count: Int, favorite: Bool = false) -> [Surprise.Photo] {
    (0..<count).map { Surprise.Photo(id: "\(name)\($0)", date: at(year, month, day, 10, $0), favorite: favorite) }
}
// A Wednesday.
private let now = at(2026, 12, 23)

@Test func surpriseJoinsAWeekend() {
    let found = Surprise.moments(day("sat", 2026, 12, 19, 3) + day("sun", 2026, 12, 20, 2), now: now, calendar: gregorian)
    #expect(found.count == 1)
    #expect(found.first?.photos.count == 5)
    #expect(found.first?.title == "Your weekend")
}

@Test func surpriseNeedsEnoughDifferentPhotos() {
    #expect(Surprise.moments(day("a", 2026, 12, 21, 2), now: now, calendar: gregorian).isEmpty)
    let burst = (0..<8).map { Surprise.Photo(id: "b\($0)", date: at(2026, 12, 21, 9, 0, $0), favorite: $0 == 5) }
    #expect(Surprise.moments(burst, now: now, calendar: gregorian).isEmpty)
    #expect(Surprise.withoutBursts(burst).map(\.id) == ["b5"])
}

@Test func surpriseLeavesOutHiddenPhotos() {
    let photos = day("a", 2026, 12, 21, 4)
    #expect(Surprise.moments(photos, hidden: ["a0", "a1"], now: now, calendar: gregorian).isEmpty)
    #expect(Surprise.moments(photos, hidden: ["a0"], now: now, calendar: gregorian).first?.photos.map(\.id) == ["a1", "a2", "a3"])
}

@Test func hidingADayHidesItsNearCopiesToo() {
    // Two shots of each, as people take them.
    let photos = day("a", 2026, 12, 21, 4).flatMap { [$0, Surprise.Photo(id: $0.id + "-twin", date: $0.date.addingTimeInterval(2), favorite: $0.id == "a2")] }
    let shown = Surprise.moments(photos, now: now, calendar: gregorian)[0].photos.map(\.id)
    #expect(shown == ["a0", "a1", "a2-twin", "a3"])
    #expect(Surprise.moments(photos, hidden: Set(shown), now: now, calendar: gregorian).isEmpty)
    #expect(Surprise.week(photos, hidden: Set(shown), now: now, calendar: gregorian) == nil)
}

@Test func surpriseNamesAndOrdersDays() {
    let photos = day("old", 2026, 3, 11, 6) + day("year", 2025, 12, 23, 6) + day("new", 2026, 12, 22, 6) + day("past", 2024, 7, 3, 4)
    #expect(Surprise.moments(photos, now: now, calendar: gregorian).map(\.title) == ["A year ago today", "Your Tuesday", "March 11", "July 3, 2024"])
}

@Test func surpriseKeepsTheBestInOrder() {
    #expect(Surprise.choose(["a", "b", "c", "d"], scores: ["a": 0.1, "b": 0.9, "c": 0.2, "d": 0.8], most: 3) == ["b", "c", "d"])
}

@Test func surpriseWordsFitEveryTemplate() {
    for template in Template.allCases { #expect(Surprise.texts(template, title: "Your weekend").count == template.lines.count) }
    #expect(Surprise.texts(.recap, title: "Your weekend") == ["Your weekend", ""])
}

@Test func surpriseGathersTheLastSevenDays() {
    let photos = day("old", 2026, 12, 16, 5) + day("a", 2026, 12, 17, 2) + day("b", 2026, 12, 22, 2)
    #expect(Surprise.week(photos, now: now, calendar: gregorian)?.photos.map(\.id) == ["a0", "a1", "b0", "b1"])
    #expect(Surprise.week(photos, hidden: ["a0", "a1"], now: now, calendar: gregorian) == nil)
}

@Test func surpriseChangesStyleEveryTime() {
    var seen: [Template] = []
    for count in [3, 6] {
        let styles = Surprise.styles(count, people: true, oneDay: true)
        for _ in 0..<20 {
            let next = Surprise.next(styles, seen: seen)
            #expect(next != seen.last)
            seen.append(next)
        }
        #expect(Set(seen.suffix(styles.count)) == Set(styles))
    }
    let wide = Surprise.styles(6, people: true, oneDay: true, wide: true)
    #expect(!wide.isEmpty && !wide.contains { !$0.suitsWide })
}

@Test func surpriseGoesOnAfterTheLastDayShown() {
    let days = Surprise.moments(day("a", 2026, 12, 21, 4) + day("b", 2026, 3, 11, 6) + day("c", 2024, 7, 3, 4), now: now, calendar: gregorian)
    #expect(days.count == 3)
    #expect(Surprise.following(days[0].photos[1].id, in: days) == [days[1], days[2], days[0]])
    #expect(Surprise.following("gone", in: days) == days)
    #expect(Surprise.following(days[0].photos[0].id, in: [days[0]]) == [days[0]])
}

@Test func moodFollowsWhatIsInThePhotos() {
    typealias Mood = Surprise.Mood
    func fits(_ things: [String: Double], people: Bool = false) -> [Mood: Double] { Dictionary(uniqueKeysWithValues: Mood.allCases.map { ($0, $0.fit(things, people: people)) }) }
    let lake = fits(["sky": 0.8, "lake": 0.6]), party = fits(["crowd": 0.7, "sky": 0.5, "people": 0.4]), friends = fits(["sky": 0.6], people: true)
    #expect(Mood.shared([lake, lake, party]) == .calm)
    #expect(Mood.shared([party, party, lake]) == .lively)
    #expect(Mood.shared([friends, friends, lake]) == .together)
    #expect(Mood.shared([]) == .calm)
    for mood in Mood.allCases { #expect(!mood.styles().isEmpty) }
    let coffee = fits(["cup": 0.7]), week = [("coffee", coffee), ("friends", friends), ("lake", lake), ("us", friends), ("party", party)]
    #expect(Mood.together.fitting(week) { $0.1 }.map(\.0) == ["friends", "us", "party"])
    #expect(Mood.lively.fitting(week) { $0.1 }.count == week.count) // one lively photo is no video
    for template in Mood.allCases.flatMap({ $0.styles(wide: true) }) { #expect(template.suitsWide) }
}
