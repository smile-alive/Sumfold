import SumfoldEngine
import Testing

struct BillTextTests {
    @Test(arguments: [
        "x\u{00A0}=\u{00A0}5\nx * 2",
        "订阅 = $19.99 in CNY\r\n# 标题\u{00A0}x",
        "plain\u{2028}text",
        "\u{FEFF}# 标题\n\u{FEFF}5",
        "",
    ])
    func editorTextIsStable(input: String) {
        let once = BillText.editorText(input)

        #expect(BillText.editorText(once) == once)
        #expect(!once.contains("\u{00A0}"))
        #expect(!once.contains("\u{FEFF}"))
    }

    /// 不可见的 BOM 会干扰标题和算式识别。
    @Test func editorTextDropsByteOrderMark() {
        let text = BillText.editorText("\u{FEFF}# 标题\n\u{FEFF}5")

        #expect(text == "# 标题\n5")
        #expect(BillText.title(of: text) == "标题")
        #expect(Calculator.evaluate(text).lines.map(\.result) == [nil, "5"])
    }

    @Test func editorTextKeepsEverythingButLineBreaksAndSpaces() {
        let text = BillText.editorText("a\u{00A0}=\u{00A0}1\r\nb")

        #expect(text == "a = 1\nb")
        #expect(Calculator.evaluate(text).lines.map(\.result) == ["1", nil])
    }

    @Test func everyLineBreakBecomesLF() {
        let text = BillText.normalizingLineBreaks("1\r2\r\n3\u{2028}4\u{2029}5\u{85}6\n\r\n7")

        #expect(text == "1\n2\n3\n4\n5\n6\n\n7")
        #expect(Calculator.evaluate(BillText.normalizingLineBreaks("1\r2\n3")).lines.map(\.result) == ["1", "2", "3"])
    }

    @Test(arguments: [
        ("# 12 月日常开销\n房租 = ¥4800", "12 月日常开销"),
        ("房租 = ¥4800\n水电 = ¥236.4", "房租 = ¥4800"),
        ("#标题", "标题"),
        ("##标题", "#标题"),
        ("#\t标题", "标题"),
        ("# 标题\r\nx = 1", "标题"),
        ("  # 缩进的标题\n$5", "缩进的标题"),
        ("#\n$5", ""),
        ("#\u{00A0}餐饮", "餐饮"),
        ("#\u{3000}餐饮", "餐饮"),
        ("# 餐饮 // c", "餐饮"),
        ("# 餐饮\u{3000}// c\n$5", "餐饮"),
        ("# 餐饮  ", "餐饮"),
        ("# a//b", "a//b"),
        ("#  双空格", "双空格"),
        // 去掉空格时保留后面的组合符。
        ("# \u{301}x", "\u{301}x"),
        ("", ""),
    ])
    func titleIsFirstLineWithoutHeaderMark(text: String, expected: String) {
        #expect(BillText.title(of: text) == expected)
    }
}
