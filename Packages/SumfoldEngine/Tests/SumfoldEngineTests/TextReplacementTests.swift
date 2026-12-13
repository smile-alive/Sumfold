import SumfoldEngine
import Testing

/// `|` 是光标，`[` 和 `]` 是选区的两端。
struct TextReplacementTests {
    @Test(arguments: [
        ("1+|2", "1 + 2", "1 + |2"),
        ("1 |+2", "1 + 2", "1 |+ 2"),
        ("1+[2]", "1 + 2", "1 + [2]"),
        ("1  |  +2", "1 + 2", "1 |+ 2"),
        ("1+  |  2", "1 + 2", "1 +| 2"),
        ("5+5  |", "5 + 5", "5 + 5|"),
        ("|1+2", "1 + 2", "|1 + 2"),
        ("a+1\n1 + |2\nb+1", "a + 1\n1 + 2\nb + 1", "a + 1\n1 + |2\nb + 1"),
        ("a+1\n1 + [2]\nb+1", "a + 1\n1 + 2\nb + 1", "a + 1\n1 + [2]\nb + 1"),
        ("a+1\n  |4\nb+1", "a + 1\n  4\nb + 1", "a + 1\n  |4\nb + 1"),
        ("[a+1\nb+1]", "a + 1\nb + 1", "[a + 1\nb + 1]"),
    ])
    func keepsSelectionNextToTheSameText(old: String, new: String, expected: String) throws {
        let (text, selection) = Self.parse(old)
        let edit = try #require(TextReplacement(from: Array(text.utf16), to: Array(new.utf16)))
        let mapped = selection.map { edit.map($0) }
        #expect(Self.render(new, mapped) == expected)
    }

    @Test func returnsNilForSameText() {
        #expect(TextReplacement(from: Array("1 + 2".utf16), to: Array("1 + 2".utf16)) == nil)
    }

    private static func parse(_ marked: String) -> (String, [Int]) {
        var text: [UInt16] = []
        var selection: [Int] = []
        for unit in marked.utf16 {
            if unit == 0x7C || unit == 0x5B || unit == 0x5D {
                selection.append(text.count)
            } else {
                text.append(unit)
            }
        }
        return (String(decoding: text, as: UTF16.self), selection)
    }

    private static func render(_ text: String, _ selection: [Int]) -> String {
        var units = Array(text.utf16)
        let markers: [UInt16] = selection.count == 1 ? [0x7C] : [0x5B, 0x5D]
        for (offset, marker) in zip(selection, markers).reversed() {
            units.insert(marker, at: offset)
        }
        return String(decoding: units, as: UTF16.self)
    }
}
