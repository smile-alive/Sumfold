import Foundation
import SumfoldLibrary
import Testing

struct ResultColumnTests {
    @Test func hintUsesTheSpaceRightOfTheLineText() {
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 100, gap: 16, minimum: 258) == 784)
    }

    @Test func hintNeverGetsLessThanTheResultColumn() {
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 700, gap: 16, minimum: 258) == 258)
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 626, gap: 16, minimum: 258) == 258)
    }
}
