import Foundation
import Testing
@testable import KeelCore

// MARK: What a line claims

@Test(arguments: [
    ("Shipping is free.", "Shipping is not free.", BriefLine.State.unsure),
    ("Shipping is not free.", "Shipping is free.", .unsure),
    ("Shipping is free.", "And shipping is always free!", .kept),
    ("Free shipping", "Free shipping isn't included.", .unsure),
    ("Annual plan costs $15.", "Annual plan costs $50.", .unsure),
    ("Annual plan costs $15.", "The annual plan costs 15 dollars.", .kept),
    ("Annual plan costs $15.", "Our yearly plan costs just fifteen dollars", .kept),
    ("Annual plan costs $15.", "The monthly plan costs $15.", .unsure),
    ("It costs $15 a month", "it costs $15 a year", .unsure),
    ("It costs $15 a month", "it costs $15 a month if you pay monthly", .kept),
    ("Costs $15", "it costs $50", .unsure),
    ("Ready in 15 minutes", "ready in 15 hours", .unsure),
    ("Ready in 15 minutes", "it's ready in fifteen minutes", .kept),
    ("Ready in 15 minutes", "it is ready in 15-minute steps", .kept),
    ("Ready in 15 minutes", "a 15-minute recipe and it's ready", .unsure),
    ("Get 20% off", "get 20 percent off today", .kept),
    ("Get 20% off", "get 30 percent off today", .unsure),
    ("Over 1,500 reviews", "over fifteen hundred reviews", .kept),
    ("Over 2 million reviews", "over two million reviews", .kept),
    ("Lasts twenty five hours", "it lasts 25 hours", .kept),
    ("We ship on Monday", "we ship on Friday", .unsure),
    ("We ship on Monday", "we ship every Monday", .kept),
    ("The Pro plan includes unlimited exports", "the Free plan includes unlimited exports", .unsure),
    ("Works without wifi", "it works with wifi", .unsure),
    ("Works without wifi", "it works with no wifi", .kept),
    ("No added sugar", "there is no added sugar in it", .kept),
    ("No added sugar", "there is added sugar in it", .unsure),
    ("Keeps water cold", "I'm not kidding, it keeps water cold all day", .kept),
    ("Keeps water cold", "it keeps water cold and doesn't leak", .kept),
    ("Keeps water cold", "it doesn't just keep water cold", .kept),
    ("Keeps water cold", "it doesn't keep water cold", .unsure),
    ("Use code SAVE20 for 20% off", "don't forget to use code SAVE20 for 20% off", .kept),
    ("Use code SAVE20 for 20% off", "use code SAVE10 for 20% off", .unsure),
    ("not greasy, not sticky", "it's greasy, not sticky", .unsure),
    ("a very nice lid", "this lid is very nice", .unsure),
    ("And this is how it looks", "it looks great on you", .missing),
    ("Shipping is free worldwide", "it is made of glass", .missing),
    ("Shipping is free worldwide", "shipping worldwide costs $5", .unsure),
]) func aLineIsOnlyKeptWhenItSaysTheSame(line: String, said: String, state: BriefLine.State) {
    #expect(briefed(said, line).briefLines.map(\.state) == [state])
}

@Test func whatPlaysIsShownWithTheLine() throws {
    var it = briefed("Hi there. | Annual plan costs $50. | Bye now.", "Annual plan costs $15.")
    let line = it.briefLines[0], heard = try #require(line.heard)
    #expect(line.state == .unsure && heard.text == "Annual plan costs $50.")
    #expect(it.take.words.first { $0.id == heard.first }?.text == "Annual" && it.take.words.first { $0.id == heard.last }?.text == "$50.")
    // Listening and saying it is right settles this sentence, and no other.
    it.agree(line)
    #expect(it.briefLines.map(\.state) == [.kept])
    it.edits.fixed[heard.last] = "$60."
    #expect(it.briefLines.map(\.state) == [.unsure])
}

@Test func theWrongPriceIsNotHiddenByTheRightOne() {
    let it = briefed("Annual plan costs $15. | It is great. | Annual plan costs $50.", "Annual plan costs $15.")
    #expect(it.briefLines.map(\.state) == [.unsure] && it.briefLines[0].heard?.text == "Annual plan costs $50.")
}

@Test func theRightSentenceComesBackBeforeAWrongOne() {
    var it = briefed("Annual plan costs $15. | It is great. | Annual plan costs $50. | Thanks for watching.", "Annual plan costs $15.")
    for word in it.take.words where word.kind == .word && ["annual", "plan", "costs", "15", "50"].contains(WordTimes.plain(word.text)) { it.edits.keep[word.id] = false }
    #expect(it.briefLines.map(\.state) == [.missing])
    it.edits = it.restoring("Annual plan costs $15.") ?? it.edits
    #expect(it.briefLines.map(\.state) == [.kept] && it.briefLines[0].heard?.text == "Annual plan costs $15.")
    // Nothing better is left to put back.
    #expect(it.restoring("Annual plan costs $15.") == nil)
}

@Test func whatThePersonAgreedToIsSaved() throws {
    var it = briefed("this lid is very nice", "a very nice lid")
    it.agree(it.briefLines[0])
    let again = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(it))
    #expect(again == it && again.briefLines.map(\.isKept) == [true])
}

// MARK: Lines that begin the same

@Test(arguments: [
    // Two facts, not two tries.
    ("We ship on Monday. | We ship on Friday.", ""),
    ("We ship on Monday we ship on Friday", ""),
    ("The starter plan costs 15 dollars a month. | The starter plan costs 50 dollars a year.", ""),
    ("The plan is not free. | The plan is free.", ""),
    ("The plan costs $15. | The plan costs $15, billed yearly.", "The plan costs $15."),
    ("I love the color. I love the feel. I love the price.", ""),
    ("it goes with jeans it goes with skirts it goes with dresses", ""),
    ("We make shoes for runners who train daily. | We make shoes for kids too.", ""),
    ("the annual plan costs $15 | the annual plan", ""),
    // Real second tries still go.
    ("We ship on Monday. | Sorry, we ship on Friday.", "We ship on Monday. Sorry,"),
    ("So today I'm going to show you how to make | So today I'm going to show you my favorite soup.", "So today I'm going to show you how to make"),
    ("The best thing about this lamp is its look. | The best thing about this lamp is how it looks.", "The best thing about this lamp is its look."),
    ("This is, sorry, this is the lid.", "This is, sorry,"),
    // "Wait" and "sorry" can be part of the line.
    ("I can't wait to show you this. | I can't wait for you to try it.", ""),
    ("I'm not sorry I bought it. | I'm not sorry I kept it.", ""),
    ("Let me show you the front. | Let me show you the back.", ""),
    ("I want to tell you. | I want to show you.", ""),
    ("the lid is steel wait the lid is glass", "the lid is steel wait"),
    ("I bought this in May. | I bought this in June.", ""),
    ("this bag holds a laptop | this bag holds a laptop and a jacket", "this bag holds a laptop"),
    ("we put it in the bag. Sorry, that was my dog. We drove off in the car.", ""),
]) func onlyRealRetakesAreCut(line: String, cut: String) { #expect(marked(line, .retake) == cut) }

@Test(arguments: [
    ("We ship on Monday. | We ship on Friday.", ["We ship on Monday."]),
    ("I love the color. I love the feel. I love the price.", []), // three in a row are meant
    ("We ship on Monday. | Sorry, we ship on Friday.", []),
    ("It's really light. | its really light so I take it", []),
    ("We make shoes for runners who train hard every day. | We make shoes for kids too.", []), // more differs than is the same
]) func linesThatBeginTheSameAreAskedAbout(line: String, early: [String]) {
    let it = project(line)
    #expect(it.alikeItems.map(\.text) == early)
}

@Test func aLineAskedAboutIsNotAskedAboutAgain() throws {
    var it = project("We ship on Monday. | We ship on Friday. | See you soon.")
    it.review = SeenCuts()
    let item = try #require(it.alikeItems.first)
    // No word is cut, so only the pauses wait for a yes. Both lines can be heard in one go.
    #expect(it.reviewItems(it.unreviewed).allSatisfy { $0.why == .pause } && item.why == .alike && item.other == "We ship on Friday.")
    #expect(item.span.start == it.take.words[0].start && item.span.end == it.take.words.first { $0.text == "Friday." }?.end)
    var cut = it
    for id in item.ids { cut.edits.keep[id] = false }
    #expect(cut.alikeItems.isEmpty && !captionWords(cut).contains("Monday."))
    it.confirmCuts(asked: Set(item.ids))
    #expect(it.alikeItems.isEmpty && captionWords(it).contains("Monday.") && !it.needsReview)
    // A project from before there was a review keeps its cuts without being asked about them now.
    var old = project("We ship on Monday. | We ship on Friday. um bye")
    old.confirmCuts(asked: Set(old.alikeItems.flatMap(\.ids)))
    #expect(!old.needsReview && old.alikeItems.isEmpty)
}

// MARK: From the outside review of December 27, as it was sent

@Test func qaNegation() {
    #expect(!BriefLine.matches("Shipping is free.", "Shipping is not free."))
}
@Test func qaPrice() {
    #expect(!BriefLine.matches("Annual plan costs $15.", "Annual plan costs $50."))
}
@Test func qaContrast() {
    let removed = marked("We ship on Monday. | We ship on Friday.", .retake)
    #expect(removed.isEmpty)
}
