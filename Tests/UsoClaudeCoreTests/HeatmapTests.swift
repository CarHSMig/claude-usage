import Testing
@testable import UsoClaudeCore

@Test func heatLevelZeroWithoutHours() {
    #expect(heatLevel(0, max: 4 * 3600) == 0)
    #expect(heatLevel(0, max: 0) == 0)
}

@Test func heatLevelQuartiles() {
    let max: Double = 4 * 3600
    #expect(heatLevel(30 * 60, max: max) == 1)
    #expect(heatLevel(90 * 60, max: max) == 2)
    #expect(heatLevel(150 * 60, max: max) == 3)
    #expect(heatLevel(240 * 60, max: max) == 4)
}
