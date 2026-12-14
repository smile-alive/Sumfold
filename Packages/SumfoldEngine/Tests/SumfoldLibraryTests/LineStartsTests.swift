import SumfoldLibrary
import Testing

struct LineStartsTests {
    @Test func emptyTextHasOneLine() {
        let starts = LineStarts("")
        #expect(starts.offsets == [0])
        #expect(starts.line(at: 0) == 0)
    }

    @Test func mapsOffsetsToLines() {
        let starts = LineStarts("ab\n\nc")
        #expect(starts.offsets == [0, 3, 4])
        #expect(starts.line(at: 2) == 0)
        #expect(starts.line(at: 3) == 1)
        #expect(starts.line(at: 4) == 2)
        #expect(starts.line(at: 5) == 2)
    }

    /// 偏移按 UTF-16 计，与 NSString 和计算结果的范围一致。
    @Test func countsUTF16Units() {
        let starts = LineStarts("😀\n¥5")
        #expect(starts.offsets == [0, 3])
    }
}
