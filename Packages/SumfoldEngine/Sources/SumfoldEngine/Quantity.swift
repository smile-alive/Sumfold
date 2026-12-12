import Foundation

/// 带可选单位的数；单位为 nil 是纯数字。
struct Quantity: Sendable, Hashable {
    var value: Decimal
    var unit: Unit?
}

enum Unit: Sendable, Hashable {
    /// ISO 4217 代码。
    case currency(String)
    case percent
}

/// 这一行算不出结果。
struct EvaluationError: Error {}

extension Decimal {
    /// `self * other`。Foundation 的乘法按两个操作数的指数之和判断范围：低于 -128 时 Int8 指数回绕，极小的积变成极大的
    /// 有限数，而且不报错；高于 127 时直接得 NaN，哪怕积表示得了（`10^64 * 10^64`）。这两种情况改用尾数相乘再按指数重建。
    func multiplied(by other: Decimal) -> Decimal {
        let exponentSum = exponent + other.exponent
        guard exponentSum < -128 || exponentSum > 127, isFinite, other.isFinite, !isZero, !other.isZero else {
            return self * other
        }
        let product = integerSignificand.multipliedFullWidth(by: other.integerSignificand)
        return Decimal(
            negative: sign != other.sign, high: product.high, low: product.low, exponent: exponentSum, roundUp: false)
    }

    /// `self / other`，保留 38 位有效数字，中点远离 0。Foundation 的除法（`/`、`NSDecimalDivide` 都一样）只把被除数
    /// 放大到 38 位再做整数除法，除数的有效位越多，商剩的有效位越少：`1 / 12345678901234567890123456789012345678` 只剩
    /// 1 位，`1 / 2^128 * 2^128` 得 0.68。商太小时舍成 0；除数为 0、商太大时是 NaN。
    func divided(by other: Decimal) -> Decimal {
        guard isFinite, other.isFinite, !other.isZero else { return .nan }
        guard !isZero else { return 0 }
        let divisor = other.integerSignificand
        var dividend = integerSignificand
        // 被除数补到至少 38 位，再乘 10^shift，商落在 1e36 到 2^128 之间：至少 37 位有效数字，又放得进 UInt128。
        let padding = max(0, 38 - Self.digitCount(dividend))
        dividend *= Self.powersOfTen[padding]
        let shift = max(0, 37 + Self.digitCount(divisor) - Self.digitCount(dividend))
        var exponent = self.exponent - other.exponent - padding - shift
        var (quotient, remainder) = divisor.dividingFullWidth(dividend.multipliedFullWidth(by: Self.powersOfTen[shift]))
        // 商只有 37 位时再除出一位，凑满 38 位。
        if quotient < Self.powersOfTen[37] {
            let (digit, rest) = divisor.dividingFullWidth(remainder.multipliedFullWidth(by: 10))
            (quotient, remainder) = (quotient * 10 + digit, rest)
            exponent -= 1
        }
        return Decimal(
            negative: sign != other.sign, high: 0, low: quotient, exponent: exponent,
            roundUp: remainder >= divisor - remainder)
    }

    /// (high × 2^128 + low) × 10^exponent，舍入到 `Decimal` 表示得了的值。尾数超过 38 位或指数低于 -128 时舍掉低位，
    /// 中点远离 0，全舍光是 0；指数高于 127 时给尾数补零，补不下是 NaN。`roundUp` 说明 low 之后已经舍掉的部分不小于半个单位。
    private init(negative: Bool, high: UInt128, low: UInt128, exponent: Int, roundUp: Bool) {
        var (high, low, exponent, roundUp) = (high, low, exponent, roundUp)
        while high != 0 || low >= Self.powersOfTen[38] || exponent < -128 {
            let (upper, carry) = high.quotientAndRemainder(dividingBy: 10)
            let (lower, digit) = UInt128(10).dividingFullWidth((carry, low))
            // 舍掉的部分不小于一半，只看最高的那一位舍掉的数字，更早舍掉的位和 `roundUp` 都不影响。
            (high, low, roundUp) = (upper, lower, digit >= 5)
            exponent += 1
        }
        if roundUp { low += 1 }
        guard low != 0 else {
            self = 0
            return
        }
        while exponent > 127, low <= UInt128.max / 10 {
            low *= 10
            exponent -= 1
        }
        guard exponent <= 127 else {
            self = .nan
            return
        }
        let words = (0..<8).map { UInt16(truncatingIfNeeded: low >> ($0 * 16)) }
        self.init(
            _exponent: Int32(exponent), _length: UInt32((low.bitWidth - low.leadingZeroBitCount + 15) / 16),
            _isNegative: negative ? 1 : 0, _isCompact: 0, _reserved: 0,
            _mantissa: (words[0], words[1], words[2], words[3], words[4], words[5], words[6], words[7]))
        NSDecimalCompact(&self)
    }

    /// 整数尾数：`self` 的绝对值是它乘以 10^exponent。
    private var integerSignificand: UInt128 {
        withUnsafeBytes(of: _mantissa) { raw in
            raw.bindMemory(to: UInt16.self).prefix(Int(_length)).reversed().reduce(0) { $0 << 16 | UInt128($1) }
        }
    }

    /// 10^0 到 10^38，10^38 仍小于 2^128。
    private static let powersOfTen: [UInt128] = (0...38).map { (0..<$0).reduce(1) { value, _ in value * 10 } }

    private static func digitCount(_ value: UInt128) -> Int {
        powersOfTen.firstIndex { $0 > value } ?? 39
    }
}

/// 货币符号写在数字前面还是后面，是一项设置。rawValue 存进偏好。
public enum CurrencySymbolPosition: String, Sendable, Hashable {
    case before, after
}

/// 货币的显示格式。符号和小数位的数据在 `Currencies`。
enum CurrencyFormat {
    /// `number` 是不带符号的数字。负号总在最前面：`-$8.00`、`-8.00 $`。
    static func format(_ number: String, negative: Bool, code: String, position: CurrencySymbolPosition) -> String {
        let sign = negative ? "-" : ""
        // 日元的「日元」和没有符号的代码都写在后面，不随设置变。
        if code == "JPY" { return sign + number + "日元" }
        guard let symbol = Currencies.symbols[code] else { return sign + number + " " + code }
        return position == .before ? sign + symbol + number : sign + number + " " + symbol
    }
}

extension Quantity {
    /// 纯数字和百分比按 `precision` 显示；货币按自己的小数位，不受 `precision` 影响。
    func formatted(precision: Int, symbolPosition: CurrencySymbolPosition) -> String {
        switch unit {
        case nil: Self.format(value, digits: precision, minimumDigits: nil)
        case .percent: Self.format(value, digits: precision, minimumDigits: nil) + "%"
        case .currency(let code):
            Self.formatCurrency(value, code: code, position: symbolPosition)
        }
    }

    private static func formatCurrency(_ value: Decimal, code: String, position: CurrencySymbolPosition) -> String {
        let digits = Currencies.digits(code)
        let text = format(value, digits: digits.maximum, minimumDigits: digits.minimum)
        let negative = text.hasPrefix("-")
        return CurrencyFormat.format(
            negative ? String(text.dropFirst()) : text, negative: negative, code: code, position: position)
    }

    /// 在 `digits` 位四舍五入，中点远离 0，整数部分每三位加 `,`。`minimumDigits` 为 nil 时整数不带小数，其他数补足到
    /// `digits` 位；否则去掉末尾的零后补足到 `minimumDigits` 位。
    static func format(_ value: Decimal, digits: Int, minimumDigits: Int?) -> String {
        var input = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, digits, .plain)
        let negative = rounded < 0
        let text = rounded.magnitude.description
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let integerDigits = Array(parts[0].utf8)
        var fraction = parts.count > 1 ? String(parts[1]) : ""
        while fraction.hasSuffix("0") {
            fraction.removeLast()
        }
        let padding = minimumDigits ?? (fraction.isEmpty ? 0 : digits)
        if fraction.count < padding {
            fraction = fraction.padding(toLength: padding, withPad: "0", startingAt: 0)
        }

        var output: [UInt8] = negative ? [UInt8(ascii: "-")] : []
        output.reserveCapacity(integerDigits.count * 4 / 3 + fraction.utf8.count + 2)
        for (index, digit) in integerDigits.enumerated() {
            if index > 0, (integerDigits.count - index) % 3 == 0 {
                output.append(UInt8(ascii: ","))
            }
            output.append(digit)
        }
        if !fraction.isEmpty {
            output.append(UInt8(ascii: "."))
            output.append(contentsOf: fraction.utf8)
        }
        return String(decoding: output, as: UTF8.self)
    }
}

/// 带单位的四则运算。纯数字取另一个操作数的单位；两种货币相加减时，右边换成左边的币种，结果跟第一个带币种的操作数。
struct Arithmetic {
    let rates: ExchangeRates?

    func apply(_ operation: Operator, _ lhs: Quantity, _ rhs: Quantity) throws -> Quantity {
        let result =
            switch operation {
            case .add: try add(lhs, rhs, negating: false)
            case .subtract: try add(lhs, rhs, negating: true)
            case .multiply: try multiply(lhs, rhs)
            case .divide: try divide(lhs, rhs)
            case .power: try power(lhs, rhs)
            }
        guard result.value.isFinite else { throw EvaluationError() }
        return result
    }

    func convert(_ quantity: Quantity, to code: String) throws -> Quantity {
        switch quantity.unit {
        case nil:
            return Quantity(value: quantity.value, unit: .currency(code))
        case .currency(code):
            return quantity
        case .currency(let from):
            guard let value = rates?.convert(quantity.value, from: from, to: code) else { throw EvaluationError() }
            return Quantity(value: value, unit: .currency(code))
        case .percent:
            throw EvaluationError()
        }
    }

    /// 两个值换到同一单位：有单位的那个的单位，两边都是货币时用左边的。
    private func aligned(_ lhs: Quantity, _ rhs: Quantity) throws -> (Decimal, Decimal, Unit?) {
        guard let leftUnit = lhs.unit else { return (lhs.value, rhs.value, rhs.unit) }
        guard let rightUnit = rhs.unit else { return (lhs.value, rhs.value, leftUnit) }
        guard leftUnit != rightUnit else { return (lhs.value, rhs.value, leftUnit) }
        guard case .currency(let code) = leftUnit, case .currency = rightUnit else { throw EvaluationError() }
        return (lhs.value, try convert(rhs, to: code).value, leftUnit)
    }

    /// `X ± N%` 是 X 乘以 (1 ± N/100)；百分比在左、右边不是百分比时算不出（`10% + $10`）。
    private func add(_ lhs: Quantity, _ rhs: Quantity, negating: Bool) throws -> Quantity {
        switch (lhs.unit, rhs.unit) {
        case (.percent, .percent):
            break
        case (_, .percent):
            let change = rhs.value.divided(by: 100)
            return Quantity(value: lhs.value.multiplied(by: negating ? 1 - change : 1 + change), unit: lhs.unit)
        case (.percent, _):
            throw EvaluationError()
        default:
            break
        }
        let (left, right, unit) = try aligned(lhs, rhs)
        return Quantity(value: negating ? left - right : left + right, unit: unit)
    }

    private func multiply(_ lhs: Quantity, _ rhs: Quantity) throws -> Quantity {
        switch (lhs.unit, rhs.unit) {
        case (.percent, nil):
            return Quantity(value: lhs.value.multiplied(by: rhs.value), unit: .percent)
        case (.percent, .currency):
            return Quantity(value: lhs.value.divided(by: 100).multiplied(by: rhs.value), unit: rhs.unit)
        case (let unit, .percent):
            return Quantity(value: lhs.value.multiplied(by: rhs.value).divided(by: 100), unit: unit)
        case (nil, let unit), (let unit, nil):
            return Quantity(value: lhs.value.multiplied(by: rhs.value), unit: unit)
        default:
            throw EvaluationError()
        }
    }

    private func divide(_ lhs: Quantity, _ rhs: Quantity) throws -> Quantity {
        guard !rhs.value.isZero else { throw EvaluationError() }
        switch (lhs.unit, rhs.unit) {
        case (let unit, .percent) where unit != .percent:
            return Quantity(value: lhs.value.divided(by: rhs.value.divided(by: 100)), unit: unit)
        case (let unit, nil):
            return Quantity(value: lhs.value.divided(by: rhs.value), unit: unit)
        case (nil, _):
            throw EvaluationError()
        default:
            let (left, right, _) = try aligned(lhs, rhs)
            return Quantity(value: left.divided(by: right), unit: nil)
        }
    }

    /// `N%` 是 N/100：`10%^2` 是 1%，不是 100%。
    private func power(_ lhs: Quantity, _ rhs: Quantity) throws -> Quantity {
        guard rhs.unit == nil else { throw EvaluationError() }
        guard lhs.unit != .percent else {
            let fraction = try power(Quantity(value: lhs.value.divided(by: 100), unit: nil), rhs)
            return Quantity(value: fraction.value.multiplied(by: 100), unit: .percent)
        }
        if Self.isInteger(rhs.value) {
            // shortcut: 超出 Int64 的整数指数一律算不出，`1^(10^20)` 也是。底数绝对值不是 1 时结果必然溢出或得 0，是 1 时
            // 要看奇偶，转成 Double 会丢掉奇偶（`(-1)^(10^20 + 1)` 得 1）。真有人需要这么大的指数时，按奇偶直接给出 ±1、0
            // 或溢出。
            guard rhs.value.magnitude <= Decimal(Int64.max) else { throw EvaluationError() }
            let exponent = NSDecimalNumber(decimal: rhs.value).int64Value
            // 负指数先取倒数再乘方，倒数精确的底数结果也精确：`0.5^-100` 和 `2^100` 相同。`0^-1` 是除以 0，得 NaN。
            let base = exponent < 0 ? Decimal(1).divided(by: lhs.value) : lhs.value
            return Quantity(value: Self.power(base, exponent.magnitude), unit: lhs.unit)
        }
        // 负数的非整数次方。不能交给 Double 判断：`0.99999999999999999999` 转成 Double 是 1，`(-8)^0.99999999999999999999`
        // 会得 -8。
        guard lhs.value >= 0 else { throw EvaluationError() }
        // shortcut: 分数指数经 Double 计算，再舍到 15 位有效数字去掉二进制误差（`27^(1/3)` 是 3 而不是
        // 3.0000000000000004）；需要超过 15 位有效数字或精确的分数次幂时，改用 Decimal 算法。
        let result = Foundation.pow(Self.double(lhs.value), Self.double(rhs.value))
        guard result.isFinite else { throw EvaluationError() }
        // 比 Decimal 的最小指数还小的结果和下溢的积一样是 0：`10^-200.5` 和 `10^-200` 一致。
        guard result.magnitude >= 1e-100 else { return Quantity(value: 0, unit: lhs.unit) }
        guard let value = Decimal(string: String(format: "%.15g", result), locale: Locale(identifier: "en_US_POSIX"))
        else { throw EvaluationError() }
        return Quantity(value: value, unit: lhs.unit)
    }

    private static func isInteger(_ value: Decimal) -> Bool {
        var input = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, 0, .plain)
        return rounded == value
    }

    /// 基于 `Decimal.multiplied(by:)` 的平方乘，Foundation 的 `pow` 内部也做乘法，有同样的指数越界 bug（`0.1^129` 得到约
    /// 1e127）。下溢得 0，溢出得到 NaN，由 `apply` 拒绝。
    private static func power(_ base: Decimal, _ exponent: UInt64) -> Decimal {
        var result: Decimal = 1
        var square = base
        var remaining = exponent
        while remaining > 0 {
            if remaining & 1 == 1 {
                result = result.multiplied(by: square)
            }
            remaining >>= 1
            if remaining > 0 {
                square = square.multiplied(by: square)
            }
        }
        return result
    }

    private static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }
}
