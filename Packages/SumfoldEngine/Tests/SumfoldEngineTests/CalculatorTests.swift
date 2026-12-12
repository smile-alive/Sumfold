import Foundation
import SumfoldEngine
import Testing

struct CalculatorTests {
    @Test func spansCoverEachRoleInUTF16Offsets() {
        let evaluation = Calculator.evaluate("# 月\n房租 = ¥4800 // 备注\n2k + 房租")

        #expect(evaluation.lines.map(\.result) == [nil, "¥4,800.00", "¥6,800.00"])
        #expect(evaluation.total?.result == "¥11,600.00")
        let spans = evaluation.lines.map(\.spans)
        #expect(
            spans.map { $0.map(\.range) } == [
                [0..<3], [4..<6, 9..<10, 10..<14, 15..<20],
                [21..<23, 26..<28],
            ])
        #expect(
            spans.map { $0.map(\.category) } == [
                [.header], [.variable, .currency, .number, .comment],
                [.number, .variable],
            ])
    }

    @Test func unknownLineKeepsHighlightingAfterTheUnknownWord() {
        let line = Calculator.evaluate("\"午饭\" $5").lines[0]

        #expect(line.result == nil)
        #expect(line.issue == .unknownWord("\""))
        #expect(line.spans.map(\.category) == [.currency, .number])
    }

    @Test func headerNeedsSpaceAfterHash() {
        let lines = Calculator.evaluate("$1\n#标题\n$2\n#\n$3\nsum").lines

        #expect(lines.map(\.result) == ["$1.00", nil, "$2.00", nil, "$3.00", "$3.00"])
        #expect(lines[1].spans.isEmpty)
        #expect(lines[1].issue == .unknownWord("#"))
        #expect(lines[3].spans.map(\.category) == [.header])
    }

    @Test func headerTrailingCommentIsAComment() {
        let line = Calculator.evaluate("# 餐饮 // c").lines[0]

        #expect(line.spans.map(\.range) == [0..<5, 5..<9])
        #expect(line.spans.map(\.category) == [.header, .comment])
    }

    @Test(arguments: [
        ("usd", "USD"), ("eur", "EUR"), ("cny", "CNY"), ("rmb", "CNY"), ("jpy", "JPY"), ("gbp", "GBP"),
        ("hkd", "HKD"), ("twd", "TWD"), ("krw", "KRW"), ("aud", "AUD"), ("cad", "CAD"), ("sgd", "SGD"),
        ("chf", "CHF"), ("nzd", "NZD"), ("thb", "THB"), ("myr", "MYR"), ("inr", "INR"), ("btc", "BTC"),
    ])
    func lowercaseCodesAfterNumberAndIn(code: String, iso: String) {
        let lines = Calculator.evaluate("100 \(code)\n100 in \(code)\n100 \(code.capitalized)").lines

        #expect(lines.allSatisfy { $0.issue == nil })
        #expect(
            lines.map(\.result)
                == Array(repeating: Calculator.format(100, currency: iso), count: 3))
    }

    @Test func fileTotalsAddUpIntoFolderTotal() throws {
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "CNY": 7, "AUD": 1.5])
        let rent = try #require(Calculator.evaluate("房租 = ¥4800", rates: rates).total)
        let trip = try #require(Calculator.evaluate("10 AUD / 3", rates: rates).total)

        #expect(rent.kind == .currency("CNY"))
        #expect(trip.kind == .currency("AUD"))
        #expect(trip.result == "A$3.33")
        #expect(Calculator.format(trip.value, currency: "AUD") == trip.result)
        var folder = Decimal(0)
        for total in [rent, trip] {
            guard case .currency(let code) = total.kind else { continue }
            folder += try #require(rates.convert(total.value, from: code, to: "CNY"))
        }
        // 4800 + 10/3 / 1.5 × 7；加舍入后的 A$3.33 会得到 4,815.54。
        #expect(Calculator.format(folder, currency: "CNY") == "¥4,815.56")
    }

    @Test func fileTotalKinds() {
        let kinds = ["5", "20%", "$5"].map { Calculator.evaluate($0).total?.kind }

        #expect(kinds == [.number, nil, .currency("USD")])
    }

    @Test func formatUsesCurrencyDigits() {
        #expect(Calculator.format(2.5, currency: nil, precision: 1) == "2.5")
        #expect(Calculator.format(8, currency: "USD", precision: 0) == "$8.00")
        #expect(Calculator.format(1234.5, currency: "KWD", precision: 6) == "1,234.500 KWD")
        #expect(Calculator.format(1234.5, currency: "JPY", precision: 6) == "1,235日元")
        #expect(Calculator.format(1, currency: "BTC", precision: 6) == "1.00 BTC")
        #expect(Calculator.format(Decimal(string: "0.002083902")!, currency: "BTC") == "0.0020839 BTC")
        #expect(Calculator.format(1.5, currency: "BTC") == "1.50 BTC")
        #expect(Calculator.format(1, currency: "CLF", precision: 0) == "1.0000 CLF")
        #expect(Calculator.format(1, currency: "UYW", precision: 0) == "1.0000 UYW")
        #expect(Calculator.format(1, currency: "UYI", precision: 6) == "1 UYI")
    }

    @Test(
        arguments: [
            ("USD", "$8.00", "8.00 $", 8), ("USD", "-$8.00", "-8.00 $", -8), ("EUR", "€3.00", "3.00 €", 3),
            ("CNY", "¥4,800.00", "4,800.00 ¥", 4800), ("GBP", "£100.00", "100.00 £", 100),
            ("KRW", "₩1,000", "1,000 ₩", 1000), ("INR", "₹100.00", "100.00 ₹", 100),
            ("RUB", "₽100.00", "100.00 ₽", 100),
            ("THB", "฿100.00", "100.00 ฿", 100), ("HKD", "HK$100.00", "100.00 HK$", 100),
            ("TWD", "NT$100.00", "100.00 NT$", 100), ("AUD", "A$1,234.50", "1,234.50 A$", 1234.5),
            ("CAD", "C$100.00", "100.00 C$", 100), ("SGD", "S$100.00", "100.00 S$", 100),
            ("JPY", "1,000日元", "1,000日元", 1000), ("AED", "1,234.50 AED", "1,234.50 AED", 1234.5),
        ] as [(String, String, String, Decimal)])
    func symbolPosition(code: String, before: String, after: String, value: Decimal) {
        #expect(Calculator.format(value, currency: code) == before)
        #expect(Calculator.format(value, currency: code, symbolPosition: .after) == after)
    }

    @Test func evaluateTakesSymbolPosition() {
        let lines = Calculator.evaluate("-€1.01\n$5 + 5%", symbolPosition: .after).lines

        #expect(lines.map(\.result) == ["-1.01 €", "5.25 $"])
    }

    @Test func bitcoinUsesTheFiatRates() {
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "BTC": 0.00001])

        #expect(
            Calculator.evaluate("1 BTC in USD\n1 BTC", rates: rates).lines.map(\.result) == [
                "$100,000.00", "1.00 BTC",
            ])
    }

    @Test func issueLineKeepsItsSpans() {
        let lines = Calculator.evaluate("\nprev * 2 // x\n0xFF + $5 // x").lines

        #expect(lines.map(\.issue) == [nil, .unknownWord("prev"), .unknownWord("xFF")])
        #expect(
            lines.map { $0.spans.map(\.category) } == [
                [], [.number, .comment], [.number, .currency, .number, .comment],
            ])
    }

    @Test func sumLinesAreAggregates() {
        let lines = Calculator.evaluate("$5\n$3\nsum\n小计 = sum // 小计\n小计").lines

        #expect(lines.map(\.result) == ["$5.00", "$3.00", "$8.00", "$8.00", "$8.00"])
        #expect(lines.map(\.isAggregate) == [false, false, true, true, false])
    }

    @Test func spansCountSurrogatePairsAsTwoUnits() {
        let lines = Calculator.evaluate("5 // 😀\n6").lines

        #expect(lines.map(\.result) == ["5", "6"])
        #expect(lines.map { $0.spans.map(\.range) } == [[0..<1, 2..<7], [8..<9]])
        #expect(lines[0].spans.map(\.category) == [.number, .comment])
    }

    @Test func reservedNameLineHasNoSpans() {
        let lines = Calculator.evaluate("sum = 2\nIN = 3").lines

        #expect(lines.map(\.issue) == [.nameIsReserved("sum"), .nameIsReserved("IN")])
        #expect(lines.map(\.spans) == [[], []])
    }

    @Test func fullWidthPunctuationKeepsOffsets() {
        let line = Calculator.evaluate("（￥２３６．４５）").lines[0]

        #expect(line.result == "¥236.45")
        #expect(line.spans.map(\.range) == [1..<2, 2..<8])
        #expect(line.spans.map(\.category) == [.currency, .number])
    }
}
