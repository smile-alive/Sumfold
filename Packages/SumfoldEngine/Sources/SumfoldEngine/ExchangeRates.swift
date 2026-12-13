import Foundation

/// Open Exchange Rates 格式的汇率快照。`rates[code]` 是一单位基准货币能换多少该币种，直接解码供应商的 JSON。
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

    /// 按 `amount × rates[to] / rates[from]` 经基准货币换算。公式和哪种货币是基准无关，所以不存基准。公开给账单库，金额排序时
    /// 把各账单的值换成显示币种再比较。
    ///
    /// 先乘后除：乘积能精确表示，只在最后的除法舍入一次。先除会在中间留下 `…4999…` 这样的误差，结果恰好在半分上时少一分。
    ///
    /// - Parameters:
    ///   - from: ISO 4217 代码，`FileTotal.Kind.currency` 的形式。
    /// - Returns: 任一币种没有汇率，或结果超出 `Decimal` 范围时为 nil。
    public func convert(_ amount: Decimal, from: String, to: String) -> Decimal? {
        guard from != to else { return amount }
        guard let fromRate = rates[from], let toRate = rates[to], !fromRate.isZero else { return nil }
        // 溢出得到 NaN，后面的步骤如 `NSDecimalNumber` 的整数转换可能把它变成一个数。乘积溢出而结果不溢出时，
        // 如巨额 IDR 换 VND，改用先除后乘，接受中间误差。
        let product = amount.multiplied(by: toRate)
        let value =
            product.isFinite ? product.divided(by: fromRate) : amount.divided(by: fromRate).multiplied(by: toRate)
        return value.isFinite ? value : nil
    }
}
