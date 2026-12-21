import Foundation
import SumfoldEngine

extension Cryptocurrency {
    // 同一个代号可能对应多种资产，查询和读取报价都按 ID 匹配。
    fileprivate var coinMarketCapID: Int {
        switch self {
        case .btc: 1
        case .eth: 1027
        case .usdt: 825
        case .usdc: 3408
        case .sol: 5426
        case .bnb: 1839
        case .xrp: 52
        case .doge: 74
        }
    }
}

enum CoinMarketCap {
    private static let assets = Dictionary(
        uniqueKeysWithValues: Cryptocurrency.allCases.map { ($0.coinMarketCapID, $0) })

    private static let url: URL = {
        guard let url = URL(string: "https://pro-api.coinmarketcap.com/v2/simple/price") else {
            preconditionFailure("Invalid CoinMarketCap URL")
        }
        return url.appending(queryItems: [
            URLQueryItem(name: "id", value: assets.keys.sorted().map(String.init).joined(separator: ",")),
            URLQueryItem(name: "convert", value: "USD"),
        ])
    }()

    static func request(apiKey: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(apiKey, forHTTPHeaderField: "X-CMC_PRO_API_KEY")
        return request
    }

    private struct Response: Decodable {
        struct Status: Decodable {
            let errorCode: Int

            private enum CodingKeys: String, CodingKey { case errorCode = "error_code" }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                // CoinMarketCap 的 error_code 既可能是整型，也可能是数字字符串。
                if let number = try? container.decode(Int.self, forKey: .errorCode) {
                    errorCode = number
                } else {
                    let text = try container.decode(String.self, forKey: .errorCode)
                    guard let number = Int(text) else { throw RatesError.badResponse }
                    errorCode = number
                }
            }
        }

        struct Asset: Decodable {
            let id: Int
            let symbol: String
            let quotes: [Quote]
        }

        struct Quote: Decodable {
            let symbol: String
            let price: Decimal
        }

        let status: Status
        let data: [Asset]
    }

    static func decode(_ data: Data, fetchedAt: Date) throws(RatesError) -> ExchangeRates {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
            response.status.errorCode == 0
        else { throw .badResponse }

        var prices: [Cryptocurrency: Decimal] = [:]
        for asset in response.data {
            guard let currency = assets[asset.id] else { continue }
            guard currency.rawValue == asset.symbol, prices[currency] == nil,
                let quote = asset.quotes.first(where: { $0.symbol == "USD" })
            else { throw .badResponse }
            prices[currency] = quote.price
        }
        guard let rates = ExchangeRates(timestamp: fetchedAt, usdPrices: prices) else { throw .badResponse }
        return rates
    }
}
