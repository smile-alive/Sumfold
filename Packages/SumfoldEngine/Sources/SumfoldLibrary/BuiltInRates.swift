import Foundation
import SumfoldEngine

extension ExchangeRates {
    /// 离线快照取自 Open Exchange Rates 的 `latest.json`。
    public static let builtIn: ExchangeRates = {
        guard let url = Bundle.module.url(forResource: "BuiltInRates", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let rates = try? JSONDecoder().decode(ExchangeRates.self, from: data)
        else { fatalError("BuiltInRates.json is missing from the SumfoldLibrary bundle or does not decode") }
        return rates
    }()
}
