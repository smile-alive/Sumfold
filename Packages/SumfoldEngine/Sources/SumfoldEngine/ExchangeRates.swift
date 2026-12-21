import Foundation

/// `rates[code]` 表示 1 USD 可兑换的目标货币数量。
public struct ExchangeRates: Sendable, Hashable, Decodable {
    public var timestamp: Date
    public var rates: [String: Decimal]

    public init(timestamp: Date, rates: [String: Decimal]) {
        self.timestamp = timestamp
        self.rates = rates
    }

    package init?(timestamp: Date, usdPrices: [Cryptocurrency: Decimal]) {
        guard !usdPrices.isEmpty else { return nil }
        var rates: [String: Decimal] = [:]
        for (currency, price) in usdPrices {
            guard price.isFinite, price > 0 else { return nil }
            let units = Decimal(1).divided(by: price)
            guard units.isFinite, units > 0 else { return nil }
            rates[currency.rawValue] = units
        }
        self.init(timestamp: timestamp, rates: rates)
    }

    private enum CodingKeys: String, CodingKey {
        case base, timestamp, rates
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = Date(timeIntervalSince1970: try container.decode(TimeInterval.self, forKey: .timestamp))
        let base = try container.decode(String.self, forKey: .base)
        guard Currencies.codes.contains(base) else {
            throw DecodingError.dataCorruptedError(
                forKey: .base, in: container, debugDescription: "Unknown base currency.")
        }
        var quotes = try container.decode([String: Decimal].self, forKey: .rates)
        guard !quotes.isEmpty, (quotes[base] ?? 1) == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .rates, in: container, debugDescription: "Missing rates or invalid base currency quote.")
        }
        quotes[base] = 1
        guard let usd = quotes["USD"], usd.isFinite, usd > 0 else {
            throw DecodingError.dataCorruptedError(
                forKey: .rates, in: container, debugDescription: "Missing or invalid USD quote.")
        }
        let normalized = usd == 1 ? quotes : quotes.mapValues { $0.divided(by: usd) }
        guard normalized.values.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw DecodingError.dataCorruptedError(
                forKey: .rates, in: container, debugDescription: "Invalid normalized rates.")
        }
        rates = normalized
    }

    /// 跨币种换算缺少汇率或结果溢出时返回 nil。
    /// 先乘后除，避免中间舍入让恰好半分的金额少进一分。
    public func convert(_ amount: Decimal, from: String, to: String) -> Decimal? {
        guard from != to else { return amount }
        guard let fromRate = rates[from], let toRate = rates[to], !fromRate.isZero else { return nil }
        // 中间乘积可能溢出，即使最终结果仍在范围内。此时先除，接受中间舍入误差。
        let product = amount.multiplied(by: toRate)
        let value =
            product.isFinite ? product.divided(by: fromRate) : amount.divided(by: fromRate).multiplied(by: toRate)
        return value.isFinite ? value : nil
    }
}
