import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

/// 规则文档的例子按 fixture `rates-builtin.json` 计算，它应是内置汇率的子集；内置汇率更新后，这里先失败，提醒同步 fixture
/// 和 docs/rules.md 里引用的数值。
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
