import Foundation
import SumfoldLibrary
import Testing

struct ResultColumnTests {
    @Test func onlyWidthBeyondTheMaximumGoesToTheSides() {
        #expect(ResultColumn.sideMargin(availableWidth: 400) == 0)
        #expect(ResultColumn.sideMargin(availableWidth: ResultColumn.maxContentWidth) == 0)
        #expect(ResultColumn.sideMargin(availableWidth: ResultColumn.maxContentWidth + 100) == 50)
    }

    @Test func hintUsesTheSpaceRightOfTheLineText() {
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 100, gap: 16, minimum: 258) == 784)
    }

    @Test func hintNeverGetsLessThanTheResultColumn() {
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 700, gap: 16, minimum: 258) == 258)
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 626, gap: 16, minimum: 258) == 258)
    }

    @Test func resultShrinksOnlyWhenWiderThanTheColumn() {
        #expect(ResultColumn.scale(textWidth: 100, columnWidth: 150) == 1)
        #expect(ResultColumn.scale(textWidth: 150, columnWidth: 150) == 1)
        #expect(ResultColumn.scale(textWidth: 300, columnWidth: 150) == 0.5)
        #expect(ResultColumn.scale(textWidth: 0, columnWidth: 150) == 1)
    }
}
