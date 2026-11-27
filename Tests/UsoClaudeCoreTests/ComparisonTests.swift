import Testing
@testable import UsoClaudeCore

@Test func percentChangeBasic() {
    #expect(percentChange(120 * 60, 100 * 60) == 20)
}

@Test func percentChangeNilWhenNoPrevious() {
    #expect(percentChange(3600, 0) == nil)
    #expect(percentChange(3600, 59) == nil)
}

@Test func percentChangeNegative() {
    #expect(percentChange(50 * 60, 100 * 60) == -50)
}

@Test func comparisonTextFormats() {
    #expect(comparisonText(percentChange(120 * 60, 100 * 60)) == "+20%")
    #expect(comparisonText(percentChange(50 * 60, 100 * 60)) == "−50%")
    #expect(comparisonText(nil) == "—")
}
