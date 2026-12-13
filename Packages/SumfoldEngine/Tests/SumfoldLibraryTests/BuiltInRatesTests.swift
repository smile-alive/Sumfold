import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

/// 更新内置汇率时，需同步更新 rates-builtin.json 和 docs/rules.md 中的示例。
struct BuiltInRatesTests {
    @Test func ruleFixtureMatchesTheBuiltInRates() throws {
        let fixture = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "SumfoldEngineTests/Fixtures/rates-builtin.json")
        let rates = try JSONDecoder().decode(ExchangeRates.self, from: Data(contentsOf: fixture))
        #expect(rates.timestamp == ExchangeRates.builtIn.timestamp)
        #expect(!rates.rates.isEmpty)
        for (code, rate) in rates.rates {
            #expect(ExchangeRates.builtIn.rates[code] == rate, "\(code)")
        }
    }
}
