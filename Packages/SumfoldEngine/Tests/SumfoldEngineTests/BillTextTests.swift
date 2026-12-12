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

    /// 粘贴带进来的 BOM 看不见，留着的话标题行不是标题，算式报引号里什么都看不见的 不认识。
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
        // 编辑器显示几行就有几个结果，结果不会落到错的行上。
        #expect(Calculator.evaluate(BillText.normalizingLineBreaks("1\r2\n3")).lines.map(\.result) == ["1", "2", "3"])
    }

    @Test(arguments: [
        ("# 12 月日常开销\n房租 = ¥4800", "12 月日常开销"),
        ("房租 = ¥4800\n水电 = ¥236.4", "房租 = ¥4800"),
        ("#标题", "#标题"),
        ("# 标题\r\nx = 1", "标题"),
        // 和 Calculator 一样，`# ` 前的空白不影响标题行，单独的 `#` 是空标题。
        ("  # 缩进的标题\n$5", "缩进的标题"),
        ("#\n$5", ""),
        // `#` 后面的空白和 Calculator 一样：NBSP、全角空格都算。
        ("#\u{00A0}餐饮", "餐饮"),
        ("#\u{3000}餐饮", "餐饮"),
        // 行尾注释和行尾空白不是标题的一部分；前面不是空白的 `//` 不是注释。
        ("# 餐饮 // c", "餐饮"),
        ("# 餐饮\u{3000}// c\n$5", "餐饮"),
        ("# 餐饮  ", "餐饮"),
        ("# a//b", "a//b"),
        // 标题两端的空白都去掉；`# ` 后面紧跟的组合符留在标题里，不随空格一起去掉。
        ("#  双空格", "双空格"),
        ("# \u{301}x", "\u{301}x"),
        ("", ""),
    ])
    func titleIsFirstLineWithoutHeaderMark(text: String, expected: String) {
        #expect(BillText.title(of: text) == expected)
    }
}
