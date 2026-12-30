import Foundation
import SumfoldEngine
import Testing

struct ThousandsSeparatorTests {
    @Test(arguments: [
        ("1,234", "1,234"),
        ("12,345,678.90", "12,345,678.90"),
        ("$1,234.5", "1,234.50 USD"),
        ("$1,234.50", "1,234.50 USD"),
        ("1,234 CNY", "1,234.00 CNY"),
        ("1,234 + 1,000", "2,234"),
        ("2,000k", "2,000,000"),
        ("1,234,567,890,123,456,789,012", "1,234,567,890,123,456,789,012"),
    ])
    func groupedDigitsAreOneNumber(input: String, expected: String) {
        #expect(Calculator.evaluate(input).lines[0].result == expected)
    }

    @Test func sumAndConversionUseTheWholeAmount() {
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "CNY": 7])
        let lines = Calculator.evaluate("$1,000\n$2,500.50\nsum\n$1,000 in CNY", rates: rates).lines

        #expect(lines.map(\.result) == ["1,000.00 USD", "2,500.50 USD", "3,500.50 USD", "7,000.00 CNY"])
    }

    @Test func spanCoversTheWholeNumber() {
        let spans = Calculator.evaluate("$1,234.5").lines[0].spans

        #expect(spans.map(\.range) == [0..<1, 1..<8])
        #expect(spans.map(\.category) == [.currency, .number])
    }

    @Test(arguments: [
        "1,2", "1,23456", "1,2345", "1234,567", "1,234,56", "1,234,5678", "0,123", "1.5,000", "1,234.5,678", "$1,23",
        "1,2 + 3",
    ])
    func malformedCommaCannotBeCalculated(input: String) {
        let line = Calculator.evaluate(input).lines[0]

        #expect(line.result == nil)
        #expect(line.issue == .cannotCalculate)
    }

    @Test(arguments: ["1,234,", "1,234, 5"])
    func trailingCommaIsUnknown(input: String) {
        #expect(Calculator.evaluate(input).lines[0].issue == .unknownWord(","))
    }
}
