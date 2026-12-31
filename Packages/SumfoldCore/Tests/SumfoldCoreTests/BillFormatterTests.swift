import Foundation
import SumfoldCore
import Testing

struct BillFormatterTests {
    @Test(arguments: [
        ("老六=100USD IN AED", "老六 = 100USD in AED"),
        ("100 USD+5*3", "100USD + 5 * 3"),
        ("$  5+5 $", "$5 + 5$"),
        ("HK$ 100", "HK$100"),
        ("100 元*2", "100元 * 2"),
        ("人民币 100+5k USD", "人民币 100 + 5k USD"),
        ("100 Chinese Yuan", "100Chinese Yuan"),
        ("10 -5", "10 - 5"),
        ("( -5 )*2", "(-5) * 2"),
        ("- $5+3", "-$5 + 3"),
        ("2^-1", "2 ^ -1"),
        ("5 %", "5%"),
        ("$5 % 3", "$5 % 3"),
        ("$5//午饭", "$5//午饭"),
        ("$5   // 午饭  ", "$5 // 午饭"),
        ("100 美元÷4", "100美元 ÷ 4"),
        ("USD 100+3.5万", "USD 100 + 3.5万"),
        ("5k USD in AED", "5k USD in AED"),
        ("1 usdt+2 UsDt", "1usdt + 2UsDt"),
        ("2 USDC+1 美元币", "2USDC + 1美元币"),
        ("  $1+$2", "  $1 + $2"),
        ("１００元＋５元", "１００元 ＋ ５元"),
    ])
    func formatsOperatorsAndAmounts(input: String, expected: String) {
        #expect(BillFormatter.format(input, rates: Self.rates) == expected)
    }

    @Test func leavesHeadersErrorsAndBlankLinesAlone() {
        let text = "# 餐饮  \n##餐饮\n3.5 万+1\n\n   \n// 注释  \nsum"
        #expect(BillFormatter.format(text) == "# 餐饮\n##餐饮\n3.5 万+1\n\n\n// 注释\nsum")
        #expect(BillFormatter.format("$5 #备注") == "$5 #备注")
    }

    @Test func spacesHeaderAndCommentMarks() {
        #expect(BillFormatter.format("#老六\n1\n2\nsum") == "# 老六\n1\n2\nsum")
        #expect(BillFormatter.format("  #老六 //午饭") == "  # 老六 // 午饭")
        #expect(BillFormatter.format("//注释\n$5 //午饭\n/// 保留\n$5//午饭") == "// 注释\n$5 // 午饭\n/// 保留\n$5//午饭")
        #expect(BillFormatter.format("#a\n#b", line: 1) == "#a\n# b")
    }

    @Test(arguments: [("#//餐饮", "#//餐饮"), ("#/餐饮", "# /餐饮")])
    func keepsHeaderTextOutOfComments(input: String, expected: String) {
        let formatted = BillFormatter.format(input)
        #expect(formatted == expected)
        #expect(BillFormatter.format(formatted) == formatted)
    }

    @Test func formatsOnlyTheRequestedLine() {
        #expect(BillFormatter.format("1+2\n3+4", line: 1) == "1+2\n3 + 4")
    }

    /// 每个用例用自己的汇率，需要汇率的行才会参与整理。
    @Test(arguments: (try? FixtureCase.load(FixtureCase.lineFiles + ["totals"])) ?? [])
    func keepsFixtureResults(fixture: FixtureCase) throws {
        expectSameOutcome(fixture.input, rates: try fixture.ratesSnapshot())
    }

    @Test(arguments: CommentInvariantTests.corpus)
    func keepsCorpusResults(text: String) {
        expectSameOutcome(text, rates: Self.rates)
    }

    /// 显示相同、值不同，也算结果变了。合计不含百分比行，看不出这种差别。
    @Test func outcomeComparesUnroundedValues() {
        let original = Calculator.evaluate("1.001%")
        let changed = Calculator.evaluate("1.002%")

        #expect(original.lines[0].result == changed.lines[0].result)
        #expect(BillFormatter.Outcome(original) != BillFormatter.Outcome(changed))
    }

    /// 规则本身不能依赖重算回退。整理后每一行的值、提示和合计都不变，再整理一次不再变化。
    private func expectSameOutcome(_ text: String, rates: ExchangeRates?) {
        let candidate = BillFormatter.candidate(text, rates: rates)
        let before = Calculator.evaluate(text, rates: rates)
        let after = Calculator.evaluate(candidate, rates: rates)
        #expect(BillFormatter.Outcome(after) == BillFormatter.Outcome(before))
        #expect(BillFormatter.format(candidate, rates: rates) == candidate)
    }

    static let rates = ExchangeRates(
        timestamp: Date(timeIntervalSince1970: 0), rates: ["USD": 1, "AED": 3.6725, "CNY": 7.2])
}
