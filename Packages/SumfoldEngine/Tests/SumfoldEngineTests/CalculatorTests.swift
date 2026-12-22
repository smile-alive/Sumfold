import Foundation
import SumfoldEngine
import Testing

struct CalculatorTests {
    @Test func spansCoverEachRoleInUTF16Offsets() {
        let evaluation = Calculator.evaluate("# 月\n房租 = ¥4800 // 备注\n2k + 房租")

        #expect(evaluation.lines.map(\.result) == [nil, "4,800.00 CNY", "6,800.00 CNY"])
        #expect(evaluation.total.fileTotal?.result(precision: 2) == "11,600.00 CNY")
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

    @Test func lineStartingWithHashIsAHeader() {
        let lines = Calculator.evaluate("$1\n#标题\n$2\n#\n$3\nsum\n$4 #备注").lines

        #expect(lines.map(\.result) == ["1.00 USD", nil, "2.00 USD", nil, "3.00 USD", "3.00 USD", nil])
        #expect(lines[1].spans.map(\.category) == [.header])
        #expect(lines[1].issue == nil)
        #expect(lines[3].spans.map(\.category) == [.header])
        #expect(lines[6].issue == .unknownWord("#"))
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

    @Test(arguments: Cryptocurrency.allCases)
    func cryptocurrencyCodesUseTheSameSyntaxAndPrecision(coin: Cryptocurrency) {
        let code = coin.rawValue
        let mixed = code.capitalized
        let lower = code.lowercased()
        let lines = Calculator.evaluate(
            "\(code) 1\n1\(lower)\n1 in \(mixed)\n\(lower) 1\n\(mixed) = 1\n0.123456785 \(code)\n1.2300 \(code)"
        ).lines

        #expect(
            lines.map(\.result) == [
                "1.00 \(code)", "1.00 \(code)", "1.00 \(code)", nil, nil, "0.12345679 \(code)", "1.23 \(code)",
            ])
        #expect(lines.map(\.issue) == [nil, nil, nil, .unknownWord(lower), .nameIsReserved(mixed), nil, nil])
    }

    @Test func fileTotalsKeepUnroundedValuesForConversion() throws {
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "CNY": 7, "AUD": 1.5])
        let rent = try #require(Calculator.evaluate("房租 = ¥4800", rates: rates).total.fileTotal)
        let trip = try #require(Calculator.evaluate("10 AUD / 3", rates: rates).total.fileTotal)

        #expect(rent.kind == .currency("CNY"))
        #expect(trip.kind == .currency("AUD"))
        #expect(trip.result(precision: 2) == "3.33 AUD")
        var sum = Decimal(0)
        for total in [rent, trip] {
            guard case .currency(let code) = total.kind else { continue }
            sum += try #require(rates.convert(total.value, from: code, to: "CNY"))
        }
        // 若先舍入到 3.33 AUD，合计会变成 4,815.54 CNY。
        #expect(Calculator.format(sum, currency: "CNY") == "4,815.56 CNY")
    }

    @Test func keyboardMarksAreValidSpellings() {
        let cases: [(code: String, text: String, isPrefix: Bool)] = [
            ("CNY", "¥", true), ("HKD", "HK$", true), ("JPY", "円", false), ("AED", "AED", false),
        ]
        for (code, text, isPrefix) in cases {
            let mark = Calculator.keyboardMark(ofCurrency: code)
            #expect(mark.text == text && mark.isPrefix == isPrefix)
            let line = isPrefix ? "\(text)5" : "5\(text == code ? " " : "")\(text)"
            #expect(Calculator.evaluate(line).lines[0].result?.hasSuffix(code) == true, "\(line)")
        }
    }

    /// 这些精确值都在舍入中点，先除后乘可能使结果偏小。
    @Test(arguments: [
        ("402.10 GBP in CNY", "3,478.13 CNY"),  // 402.10 × 6.678 / 0.772032 = 3478.125
        ("884.62 GBP in CNY", "7,651.88 CNY"),  // = 7651.875
        ("643.36 GBP in HKD", "6,527.41 HKD"),  // = 6527.405
        ("222.6 CNY in BHD", "12.561 BHD"),  // 222.6 × 0.376815 / 6.678 = 12.5605
    ])
    func conversionRoundsTheExactValue(line: String, expected: String) {
        // 用字符串构造 Decimal，避免浮点字面量引入误差。
        let rates = ExchangeRates(
            timestamp: .now,
            rates: ["USD": "1", "GBP": "0.772032", "CNY": "6.678", "HKD": "7.832886", "BHD": "0.376815"].mapValues {
                Decimal(string: $0)!
            })

        #expect(Calculator.evaluate(line, rates: rates).lines[0].result == expected)
    }

    @Test func conversionSurvivesAnOverflowingProduct() {
        func power(_ exponent: Int, times significand: Decimal = 1) -> Decimal {
            Decimal(sign: .plus, exponent: exponent, significand: significand)
        }
        let rates = ExchangeRates(timestamp: .now, rates: ["AAA": power(50), "BBB": power(50, times: 4)])

        // 中间乘积 4e170 超出 Decimal 范围，最终结果 4e120 仍可表示。
        #expect(rates.convert(power(120), from: "AAA", to: "BBB") == power(120, times: 4))
    }

    @Test func overflowingNumbersDoNotBreakTheAmountTotal() {
        let huge = "2 * 10^165"

        #expect(Calculator.evaluate("$5\n\(huge)\n\(huge)\n$7").total.fileTotal?.result(precision: 2) == "12.00 USD")
        #expect(Calculator.evaluate("\(huge)\n\(huge)").total == .cannotCalculate)
    }

    @Test func fileTotalKinds() {
        let kinds = ["5", "20%", "$5"].map { Calculator.evaluate($0).total.fileTotal?.kind }

        #expect(kinds == [.number, nil, .currency("USD")])
    }

    @Test func formatUsesCurrencyDigits() {
        #expect(Calculator.format(2.5, currency: nil, precision: 1) == "2.5")
        #expect(Calculator.format(8, currency: "USD", precision: 0) == "8.00 USD")
        #expect(Calculator.format(1234.5, currency: "KWD", precision: 6) == "1,234.500 KWD")
        #expect(Calculator.format(1234.5, currency: "JPY", precision: 6) == "1,235 JPY")
        #expect(Calculator.format(1, currency: "BTC", precision: 6) == "1.00 BTC")
        #expect(Calculator.format(Decimal(string: "0.002083902")!, currency: "BTC") == "0.0020839 BTC")
        #expect(Calculator.format(1.5, currency: "BTC") == "1.50 BTC")
        #expect(Calculator.format(1, currency: "CLF", precision: 0) == "1.0000 CLF")
        #expect(Calculator.format(1, currency: "UYW", precision: 0) == "1.0000 UYW")
        #expect(Calculator.format(1, currency: "UYI", precision: 6) == "1 UYI")
    }

    @Test func fileTotalFormattedCapsCurrencyDigitsAtTwo() {
        #expect(Calculator.evaluate("1000 JPY").total.fileTotal?.formatted(precision: 2) == "1,000 JPY")
        #expect(Calculator.evaluate("$12.5").total.fileTotal?.formatted(precision: 0) == "12.50 USD")
        #expect(Calculator.evaluate("100.12345678 USDT").total.fileTotal?.formatted(precision: 4) == "100.12 USDT")
        #expect(Calculator.evaluate("0.006 BTC").total.fileTotal?.formatted(precision: 4) == "0.01 BTC")
        #expect(Calculator.evaluate("12.345 KWD").total.fileTotal?.formatted(precision: 4) == "12.35 KWD")
        #expect(Calculator.evaluate("12.3456").total.fileTotal?.formatted(precision: 2) == "12.35")
        #expect(Calculator.evaluate("12.3456").total.fileTotal?.formatted(precision: 4) == "12.3456")
    }

    /// 拷贝的合计和编辑区的结果写法一致，不受列表的两位小数限制。
    @Test func fileTotalResultKeepsAllCurrencyDigits() {
        #expect(Calculator.evaluate("0.002083902 BTC").total.fileTotal?.result(precision: 2) == "0.0020839 BTC")
        #expect(Calculator.evaluate("12.3456").total.fileTotal?.result(precision: 4) == "12.3456")
    }

    @Test(
        arguments: [
            ("USD", "8.00 USD", 8), ("USD", "-8.00 USD", -8), ("CNY", "4,800.00 CNY", 4800),
            ("KRW", "1,000 KRW", 1000), ("HKD", "100.00 HKD", 100), ("JPY", "1,000 JPY", 1000),
            ("AED", "1,234.50 AED", 1234.5),
        ] as [(String, String, Decimal)])
    func currencyShowsCode(code: String, expected: String, value: Decimal) {
        #expect(Calculator.format(value, currency: code) == expected)
    }

    @Test func symbolInputShowsCode() {
        let lines = Calculator.evaluate("-€1.01\n$5 + 5%\n¥4800\nHK$100").lines

        #expect(lines.map(\.result) == ["-1.01 EUR", "5.25 USD", "4,800.00 CNY", "100.00 HKD"])
    }

    @Test func bitcoinConvertsUsingASuppliedQuote() {
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "BTC": 0.00001])

        #expect(
            Calculator.evaluate("1 BTC in USD\n1 BTC", rates: rates).lines.map(\.result) == [
                "100,000.00 USD", "1.00 BTC",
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

        #expect(lines.map(\.result) == ["5.00 USD", "3.00 USD", "8.00 USD", "8.00 USD", "8.00 USD"])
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

        #expect(line.result == "236.45 CNY")
        #expect(line.spans.map(\.range) == [1..<2, 2..<8])
        #expect(line.spans.map(\.category) == [.currency, .number])
    }
}
