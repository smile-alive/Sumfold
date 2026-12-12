import Foundation
import SumfoldEngine

public struct FolderTotal: Sendable, Hashable {
    /// 未舍入。文件夹下有金额账单时单位是显示币种，只有纯数字账单时是纯数字。
    public var value: Decimal
    /// `value` 按结果列的格式排好的文字。
    public var result: String
}

extension Folder {
    /// 文件夹合计（docs/prd.md 4.1）：本文件夹下任意层级的账单合计。有带币种的账单时只加它们，换算成 `currency`，
    /// 纯数字账单不计入，以免没有币种的数混进金额；没有带币种的账单时是纯数字之和，不带币种；
    /// 都没有时合计为 0，按 `currency` 显示。没有值的账单（有报错行、缺汇率、没有可加的行）跳过。
    /// 内容列的分组合计对子文件夹调用本方法。
    ///
    /// - Parameters:
    ///   - currency: 显示币种，ISO 4217 代码。
    ///   - symbolPosition: `result` 的货币符号位置。
    /// - Returns: 某张账单的币种或 `currency` 没有汇率、某张账单或某个子文件夹读不出来时为 nil：
    ///   少算一部分不如不显示，文件夹不会显示错误的和。
    public func total(
        in currency: String, rates: ExchangeRates, precision: Int, symbolPosition: CurrencySymbolPosition = .before
    ) -> FolderTotal? {
        guard let sum = sum(in: currency, rates: rates) else { return nil }
        // 只有纯数字时显示纯数字；都没有时沿用 0 加显示币种。
        let unit = sum.hasNumbers && !sum.hasAmounts ? nil : currency
        let value = unit == nil ? sum.numbers : sum.amounts
        guard value.isFinite else { return nil }
        return FolderTotal(
            value: value,
            result: Calculator.format(value, currency: unit, precision: precision, symbolPosition: symbolPosition))
    }

    private struct Sum {
        var amounts = Decimal.zero
        var numbers = Decimal.zero
        var hasAmounts = false
        var hasNumbers = false
    }

    // 金额和纯数字分开累加：子文件夹只有纯数字时自己显示纯数字之和，上层有金额时又不能把它算进去。
    private func sum(in currency: String, rates: ExchangeRates) -> Sum? {
        guard isReadable else { return nil }
        var sum = Sum()
        for bill in bills {
            guard bill.isReadable else { return nil }
            guard let total = bill.total else { continue }
            switch total.kind {
            case .number:
                sum.numbers += total.value
                sum.hasNumbers = true
            case .currency(let code):
                guard let converted = rates.convert(total.value, from: code, to: currency) else { return nil }
                sum.amounts += converted
                sum.hasAmounts = true
            }
        }
        for folder in folders {
            guard let folderSum = folder.sum(in: currency, rates: rates) else { return nil }
            sum.amounts += folderSum.amounts
            sum.numbers += folderSum.numbers
            sum.hasAmounts = sum.hasAmounts || folderSum.hasAmounts
            sum.hasNumbers = sum.hasNumbers || folderSum.hasNumbers
        }
        return sum
    }
}
