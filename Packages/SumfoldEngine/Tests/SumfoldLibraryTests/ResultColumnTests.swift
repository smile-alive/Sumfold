import Foundation
import SumfoldLibrary
import Testing

struct ResultColumnTests {
    @Test func hintUsesTheSpaceRightOfTheLineText() {
        // 正文末尾在 x = 100，右边缘 900：提示可以占 900 - 100 - 16。
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 100, gap: 16, minimum: 258) == 784)
    }

    @Test func hintNeverGetsLessThanTheResultColumn() {
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 700, gap: 16, minimum: 258) == 258)
        #expect(ResultColumn.hintWidth(right: 900, lineEnd: 626, gap: 16, minimum: 258) == 258)
    }
}
