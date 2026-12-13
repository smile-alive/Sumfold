import Foundation

/// `rates[code]` 表示一单位基准货币可兑换的目标货币数量。
public struct ExchangeRates: Sendable, Hashable, Decodable {
    public var timestamp: Date
    public var rates: [String: Decimal]

    public init(timestamp: Date, rates: [String: Decimal]) {
        self.timestamp = timestamp
        self.rates = rates
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp, rates
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = Date(timeIntervalSince1970: try container.decode(TimeInterval.self, forKey: .timestamp))
        rates = try container.decode([String: Decimal].self, forKey: .rates)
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
