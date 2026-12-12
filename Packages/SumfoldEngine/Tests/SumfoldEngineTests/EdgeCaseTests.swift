import Foundation
import SumfoldEngine
import Testing

/// 用例表之外仍要给出合理结果的输入：币种和变量按位置解析、数值极限，以及没人会故意输入的粘贴文本。
struct EdgeCaseTests {
    /// 币种名开头、但比币种名长的词是变量名；紧贴数字的币种和数量级照常。
    @Test(
        arguments: [
            ("元旦 = 3\n元旦 * 2", ["3", "6"]),
            ("美元汇率 = 7\n美元汇率 * 2", ["7", "14"]),
            ("2k元", ["¥2,000.00"]),
        ] as [(String, [String?])])
    func currencyAndMagnitudeArePositional(input: String, expected: [String?]) {
        let lines = Calculator.evaluate(input).lines

        #expect(lines.map(\.result) == expected)
        #expect(lines.allSatisfy { $0.issue == nil })
    }

    /// 以币种名开头、比它长的变量名，在任何位置引用都和直接写它的值一样，不会被读成金额。和币种写法完全相同的名字是保留字，
    /// 只配非空的后缀。
    @Test func variableStartingWithCurrencyNameIsTheVariable() {
        let currencies = ["元", "美元", "人民币", "港币", "日元", "比特币", "usd", "USD"]
        let others = ["k", "M", "万", "亿", "中文", "_", "x"]
        let suffixes = ["1", "2025", "a", "_1", "宝"]
        let contexts = ["N", "(N)", "-N", "N * 2", "2 * N", "N + 1", "$5 + N", "N%"]
        let names = (currencies + others).flatMap { name in suffixes.map { name + $0 } } + others
        var mismatches: [String] = []
        for name in names {
            for context in contexts {
                let reference = context.replacingOccurrences(of: "N", with: name)
                let lines = Calculator.evaluate("\(name) = 7\n\(reference)").lines
                let literal = Calculator.evaluate(context.replacingOccurrences(of: "N", with: "7")).lines[0]
                if lines[0].result != "7" || lines[1].result != literal.result || lines[1].issue != literal.issue {
                    mismatches.append(reference)
                }
            }
        }

        #expect(mismatches == [])
    }

    /// 后台任务的栈只有 512 KB，几百层不设限的递归就会让进程崩溃。括号、正负号和运算符的右边合计最多嵌套 64 层，顶层不算。
    @Test(arguments: ["(", "-", "+", "-(", "1^"])
    func nestingStopsAt64Levels(prefix: String) async {
        let closing = prefix.hasSuffix("(") ? ")" : ""
        let levels = prefix == "-(" ? 2 : 1
        func nested(_ count: Int) -> String {
            String(repeating: prefix, count: count / levels) + "1" + String(repeating: closing, count: count / levels)
        }

        let results = await Task.detached {
            [nested(64), nested(64 + levels), nested(1000)].map { Calculator.evaluate($0).lines[0].result }
        }.value

        // 64 个负号是偶数个，结果仍是 1。`-(` 每次套两层，下一档是 66 层。
        #expect(results == ["1", nil, nil])
    }

    /// 运算符的右边也占一层：`1 + ` 后面只能再套 63 层括号。每层 `1+1*(` 占三层，debug 构建下不计这些层会在 50 层左右爆栈。
    @Test func operandsOnTheRightCountAsLevels() async {
        func nested(_ unit: String, _ count: Int) -> String {
            String(repeating: unit, count: count) + "1" + String(repeating: ")", count: count)
        }

        let results = await Task.detached {
            [nested("(", 63), nested("(", 64), nested("1+1*(", 21), nested("1+1*(", 22), nested("1+1*(", 1000)]
                .map { text in Calculator.evaluate("1 + " + text).lines[0].result }
        }.value

        #expect(results == ["2", nil, "23", nil, nil])
    }

    /// 字面量的有效数字最多 38 位，多出的位数 `Decimal` 会悄悄截掉，所以报 无法计算；末尾的零不算有效数字。
    @Test func literalsKeepAtMost38SignificantDigits() {
        let lines = Calculator.evaluate(
            [
                String(repeating: "9", count: 38), String(repeating: "9", count: 39),
                "1234567890123456789012345678901234567899", "1" + String(repeating: "0", count: 50),
                "0.0000000000" + String(repeating: "1", count: 38),
            ].joined(separator: "\n")
        ).lines

        #expect(
            lines.map(\.result) == [
                "99,999,999,999,999,999,999,999,999,999,999,999,999", nil, nil,
                "100,000,000,000,000,000,000,000,000,000,000,000,000,000,000,000,000", "0",
            ])
        #expect(lines.map(\.issue) == [nil, .cannotCalculate, .cannotCalculate, nil, nil])
    }

    @Test(arguments: [
        ("0.1^129", "0"),
        ("0.1^128", "0"),
        ("0.1^64 * 0.1^65", "0"),
        ("0.1^100 * 0.1^100 + 1", "1"),
        ("$1 * 0.1^200", "$0.00"),
        ("0.1^128 + 5%", "0"),
        ("5% * 0.1^128", "0%"),
        ("2^10", "1,024"),
        ("0.5^-3", "8"),
        ("10^-200", "0"),
        ("10^-200.5", "0"),
        ("$10^-200", "$0.00"),
        ("0." + String(repeating: "0", count: 130) + "1", "0"),
    ])
    func tinyResultsAreZeroNotHuge(input: String, expected: String) {
        #expect(Calculator.evaluate(input).lines.map(\.result) == [expected])
    }

    /// 上溢、除以 0、超出 Int64 的整数指数和负数的非整数次方报 无法计算：`0.5^-1000` 是 2^1000，超过约 3.4e165 的上限。
    /// 大整数指数转成 Double 会丢掉奇偶，指数离整数很近时转成 Double 就成了整数，所以都不交给 Double。
    @Test(arguments: [
        "0^-1", "0.5^-1000", "10^200 * 10^200", "4 * 10^165", "10^166", "(-1)^9223372036854775809", "(-1)^(10^20 + 1)",
        "(-8)^0.99999999999999999999", "(-8)^1.0000000000000001",
    ])
    func overflowHasNoResult(input: String) {
        #expect(Calculator.evaluate(input).lines.map(\.issue) == [.cannotCalculate])
    }

    /// 除法和指数越界的乘法按尾数自己算，保留 38 位有效数字。Foundation 的除法在除数位数多时商只剩几位，乘法在指数之和
    /// 低于 -128 时归零、高于 127 时得 NaN，这些式子都会悄悄得出错的数。
    @Test(
        arguments: [
            ("0.5^-60", "1,152,921,504,606,846,976"),
            ("0.5^-100 - 2^100", "0"),
            ("1 / 2^128 * 2^128", "1"),
            ("$100 / 7^42 * 7^42", "$100.00"),
            ("$1 / 12345678901234567890123456789012345678 * 10^38", "$8.10"),
            ("100 / \(Self.sevens) * \(Self.sevens)", "100"),
            (
                "-12345678901234567890123456789012345678 / 7",
                "-1,763,668,414,462,081,127,160,493,827,001,763,668.3000000000"
            ),
            ("-2/3", "-0.6666666667"),
            // 2^127 的尾数有 39 位，被除数和除数各走一次。
            ("2^127 / 2 - 2^126", "0"),
            ("1 / 2^127 * 2^127", "1"),
            ("(1/3/10^30) * (1/3/10^30) * 10^70", "1,111,111,111.1111111111"),
            ("0.5^200 * 2^200", "1"),
            ("(1/7)^64 * 7^64", "1"),
            ("1/7^50 * 10^42", "0.5560297122"),
            ("0.5^-200 / 2^200", "1"),
            ("10^-120 * 10^120", "1"),
            ("10^-129 * 10^129", "0"),
            ("10^128 / 10^127", "10"),
            ("3 * 10^165 / 10^165", "3"),
            ("10^-120", "0"),
            ("1/10^95", "0"),
            ("$1 + 0.\(Self.zeros95)1%", "$1.00"),
            ("(-1)^9223372036854775807", "-1"),
        ] as [(String, String)])
    func arithmeticKeeps38SignificantDigits(input: String, expected: String) {
        #expect(Calculator.evaluate(input, precision: 10).lines.map(\.result) == [expected])
    }

    private static let sevens = String(repeating: "7", count: 38)
    private static let zeros95 = String(repeating: "0", count: 95)

    @Test func tinyProductInConversionIsZero() {
        let tiny = Decimal(sign: .plus, exponent: -40, significand: 1)
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "XTS": tiny])

        #expect(rates.convert(Decimal(sign: .plus, exponent: -90, significand: 1), from: "USD", to: "XTS") == 0)
    }

    @Test func overflowingMagnitudeHasNoResult() {
        let huge = String(repeating: "9", count: 160) + "亿"
        let evaluation = Calculator.evaluate("\(huge)\n\(huge) + 1\n2 ^ \(huge)")

        #expect(evaluation.lines.map(\.result) == [nil, nil, nil])
        #expect(evaluation.lines.map(\.issue) == Array(repeating: .cannotCalculate, count: 3))
        #expect(evaluation.total == nil)
    }

    /// 分数次幂经 Double 计算，舍到 15 位有效数字后没有二进制误差。
    @Test func fractionalPowerHasNoFloatingPointNoise() {
        let lines = Calculator.evaluate("27^(1/3)\n(¥15000 / ¥10000)^(1/5) - 1", precision: 10).lines

        #expect(lines.map(\.result) == ["3", "0.0844717712"])
    }

    @Test func overflowingConversionHasNoResult() {
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "JPY": 1e100])

        #expect(Calculator.evaluate("$10^100 in JPY", rates: rates).lines[0].result == nil)
    }

    /// 没有汇率时人民币加不进美元的段落，空行之后的新段照常。
    @Test func blockThatCannotBeAddedHasNoSumUntilNextBlock() {
        let lines = Calculator.evaluate("$10\n100 CNY\nsum\n\n$3\nsum").lines

        #expect(lines.map(\.result) == ["$10.00", "¥100.00", nil, nil, "$3.00", "$3.00"])
        #expect(lines[2].issue == .cannotCalculate)
    }

    /// 只有注释的行等于这一行不存在，不结束 `sum` 的范围；前面有空白的注释行也一样。真正的空行仍然结束范围。
    @Test(
        arguments: [
            ("$1\n// 注释\n$2\nsum", ["$1.00", nil, "$2.00", "$3.00"]),
            ("$1\n   // 缩进的注释\n$2\nsum", ["$1.00", nil, "$2.00", "$3.00"]),
            ("$1\n// 注释\n\n$2\nsum", ["$1.00", nil, nil, "$2.00", "$2.00"]),
        ] as [(String, [String?])])
    func commentLineDoesNotEndTheBlock(input: String, expected: [String?]) {
        #expect(Calculator.evaluate(input).lines.map(\.result) == expected)
    }

    /// `-` 不是词字符，夹在两个词中间也是减号，和 `收入 - 支出` 一样。
    @Test(
        arguments: [
            ("收入 = ¥8000\n支出 = ¥3000\n收入-支出", "¥5,000.00"),
            ("a = 10\nb = 3\nc = 2\na-b-c", "5"),
            ("a = 10\nb = 3\n(a-b) * 2", "14"),
            ("Wi = 1\nFi = 2\nWi-Fi", "-1"),
        ] as [(String, String)])
    func hyphenIsAlwaysMinus(input: String, expected: String) {
        let lines = Calculator.evaluate(input).lines

        #expect(lines.last?.result == expected)
        #expect(lines.allSatisfy { $0.issue == nil })
    }

    @Test func loneSumOfEmptyBlockHasNoResult() {
        let lines = Calculator.evaluate("sum\n$5\n\nsum").lines

        #expect(lines.map(\.result) == [nil, "$5.00", nil, nil])
        #expect(lines.allSatisfy { $0.issue == nil })
    }

    @Test(
        arguments: [
            ("x\u{00A0}=\u{00A0}5\nx * 2", ["5", "10"]),
            ("房租\u{3000}= 4800\n房租 * 2", ["4,800", "9,600"]),
            ("5\u{3000}+ 3", ["8"]),
            ("$1\n\u{3000}\u{00A0}\n$2\nsum", ["$1.00", nil, "$2.00", "$2.00"]),
        ] as [(String, [String?])])
    func wideSpacesAreSpaces(input: String, expected: [String?]) {
        #expect(Calculator.evaluate(input).lines.map(\.result) == expected)
    }

    /// 名字两端的制表符会被去掉；名字中间有空白就不是单个词，不定义任何东西。
    @Test(
        arguments: [
            ("x\t= 5\nx * 2", ["5", "10"]),
            ("a\tb = 5\na\tb * 2", [nil, nil]),
        ] as [(String, [String?])])
    func definitionNeedsOneWord(input: String, expected: [String?]) {
        #expect(Calculator.evaluate(input).lines.map(\.result) == expected)
    }

    /// 变量名必须是整个词：`饭`、`房租` 不会在 `早饭`、`这个月的房租涨了` 里被引用。中文后面的数字属于这个词，`房租1` 是一个名字。
    @Test(
        arguments: [
            ("饭 = ¥30\n早饭", ["¥30.00", nil], [nil, .unknownWord("早饭")]),
            ("房租 = ¥4800\n这个月的房租涨了 200", ["¥4,800.00", nil], [nil, .unknownWord("这个月的房租涨了")]),
            ("房租 = ¥4800\n房租 * 12\n(房租+100)", ["¥4,800.00", "¥57,600.00", "¥4,900.00"], [nil, nil, nil]),
            ("房租_1 = 5\n房租_1 * 2", ["5", "10"], [nil, nil]),
            ("房租1 = 5\n房租1 * 2", ["5", "10"], [nil, nil]),
        ] as [(String, [String?], [LineIssue?])])
    func variableIsAWholeWord(input: String, expected: [String?], issues: [LineIssue?]) {
        let lines = Calculator.evaluate(input).lines

        #expect(lines.map(\.result) == expected)
        #expect(lines.map(\.issue) == issues)
    }

    /// 组合符接在词字符后面是词的一部分：NFD 写法的名字能定义，和 NFC 写法是同一个变量。
    @Test(
        arguments: [
            ("cafe\u{301} = 5\ncafé * 2", ["5", "10"]),
            ("café = 5\ncafe\u{301} * 2", ["5", "10"]),
            ("नमस्ते = 5\nनमस्ते * 2", ["5", "10"]),
            ("カ\u{3099}ム = 5\nガム * 2", ["5", "10"]),
        ] as [(String, [String?])])
    func combiningMarksBelongToTheWord(input: String, expected: [String?]) {
        #expect(Calculator.evaluate(input).lines.map(\.result) == expected)
    }

    /// 回显不切开用户看到的一个字符：词带着组合符，不是词字符时是一个字素（ZWJ 连起来的 emoji、国旗、变体选择符、肤色）。
    @Test(
        arguments: [
            ("cafe\u{301} $5", "cafe\u{301}"),
            ("$5 in cafe\u{301}", "cafe\u{301}"),
            ("नमस्ते $5", "नमस्ते"),
            ("👨‍👩‍👧 $5", "👨‍👩‍👧"),
            ("🇨🇳 $5", "🇨🇳"),
            ("❤️ $5", "❤️"),
            ("👍🏽 $5", "👍🏽"),
            ("$5 😀 $3 ❤️", "😀"),
        ])
    func unknownEchoesWholeCharacters(input: String, echo: String) {
        #expect(Calculator.evaluate(input).lines.map(\.issue) == [.unknownWord(echo)])
    }
}
