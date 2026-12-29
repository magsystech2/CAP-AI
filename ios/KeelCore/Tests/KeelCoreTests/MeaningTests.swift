import Testing
@testable import KeelCore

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
