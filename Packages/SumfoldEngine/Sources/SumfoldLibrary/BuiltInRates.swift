import Foundation
import SumfoldEngine

extension ExchangeRates {
    public static func combined(fiat: RatesSnapshot?, crypto: RatesSnapshot?) -> ExchangeRates {
        var combined = fiat?.rates ?? .builtIn
        if let crypto {
            combined.rates.merge(crypto.rates.rates, uniquingKeysWith: { _, price in price })
        }
        return combined
    }

    /// 离线快照取自 Open Exchange Rates 的 `latest.json`。
    public static let builtIn: ExchangeRates = {
        guard let url = Bundle.module.url(forResource: "BuiltInRates", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let rates = try? JSONDecoder().decode(ExchangeRates.self, from: data)
        else { fatalError("BuiltInRates.json is missing from the SumfoldLibrary bundle or does not decode") }
        return rates
    }()
}
