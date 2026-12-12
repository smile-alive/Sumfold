import Foundation
import SumfoldEngine

extension ExchangeRates {
    /// 随 app 发布的离线汇率快照，没填 App ID 时使用，见 docs/prd.md 5.7。
    /// 内容是一次 Open Exchange Rates `latest.json` 响应的 `base`、`timestamp`、`rates` 三个字段。
    public static let builtIn: ExchangeRates = {
        guard let url = Bundle.module.url(forResource: "BuiltInRates", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let rates = try? JSONDecoder().decode(ExchangeRates.self, from: data)
        else { fatalError("BuiltInRates.json is missing from the SumfoldLibrary bundle or does not decode") }
        return rates
    }()
}
