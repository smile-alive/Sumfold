import Foundation

struct Quantity: Sendable, Hashable {
    var value: Decimal
    var unit: Unit?
}

enum Unit: Sendable, Hashable {
    case currency(String)
    case percent
}

struct EvaluationError: Error {}

extension Decimal {
    /// 指数之和低于 -128 时，Foundation 的乘法可能把极小值算成极大值。超过 127 时，可表示的积也可能变成 NaN。
    /// 这两种情况都先乘整数尾数，再调整指数。
    func multiplied(by other: Decimal) -> Decimal {
        let exponentSum = exponent + other.exponent
        guard exponentSum < -128 || exponentSum > 127, isFinite, other.isFinite, !isZero, !other.isZero else {
            return self * other
        }
        let product = integerSignificand.multipliedFullWidth(by: other.integerSignificand)
        return Decimal(
            negative: sign != other.sign, high: product.high, low: product.low, exponent: exponentSum, roundUp: false)
    }

    /// Foundation 除法遇到长除数时会丢失有效位，`1 / 2^128 * 2^128` 只能得到 0.68。
    /// 这里保留 38 位有效数字，中点远离零。除零或上溢返回 NaN。
    func divided(by other: Decimal) -> Decimal {
        guard isFinite, other.isFinite, !other.isZero else { return .nan }
        guard !isZero else { return 0 }
        let divisor = other.integerSignificand
        var dividend = integerSignificand
        // 缩放被除数，使商至少有 37 位且能放入 UInt128。
        let padding = max(0, 38 - Self.digitCount(dividend))
        dividend *= Self.powersOfTen[padding]
        let shift = max(0, 37 + Self.digitCount(divisor) - Self.digitCount(dividend))
        var exponent = self.exponent - other.exponent - padding - shift
        var (quotient, remainder) = divisor.dividingFullWidth(dividend.multipliedFullWidth(by: Self.powersOfTen[shift]))
        if quotient < Self.powersOfTen[37] {
            let (digit, rest) = divisor.dividingFullWidth(remainder.multipliedFullWidth(by: 10))
            (quotient, remainder) = (quotient * 10 + digit, rest)
            exponent -= 1
        }
        return Decimal(
            negative: sign != other.sign, high: 0, low: quotient, exponent: exponent,
            roundUp: remainder >= divisor - remainder)
    }

    /// 将 `(high × 2^128 + low) × 10^exponent` 舍入到 Decimal 的范围内。
    /// `roundUp` 表示已舍去的部分至少为半个单位。
    private init(negative: Bool, high: UInt128, low: UInt128, exponent: Int, roundUp: Bool) {
        var (high, low, exponent, roundUp) = (high, low, exponent, roundUp)
        while high != 0 || low >= Self.powersOfTen[38] || exponent < -128 {
            let (upper, carry) = high.quotientAndRemainder(dividingBy: 10)
            let (lower, digit) = UInt128(10).dividingFullWidth((carry, low))
            // 中点远离零，只有舍去的最高位决定是否进位。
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
        let words = InlineArray<8, UInt16> { UInt16(truncatingIfNeeded: low >> ($0 * 16)) }
        self.init(
            _exponent: Int32(exponent), _length: UInt32((low.bitWidth - low.leadingZeroBitCount + 15) / 16),
            _isNegative: negative ? 1 : 0, _isCompact: 0, _reserved: 0,
            _mantissa: (words[0], words[1], words[2], words[3], words[4], words[5], words[6], words[7]))
        NSDecimalCompact(&self)
    }

    /// 绝对值等于整数尾数乘以 `10^exponent`。
    private var integerSignificand: UInt128 {
        withUnsafeBytes(of: _mantissa) { raw in
            raw.bindMemory(to: UInt16.self).prefix(Int(_length)).reversed().reduce(0) { $0 << 16 | UInt128($1) }
        }
    }

    private static let powersOfTen: [UInt128] = (0...38).map { (0..<$0).reduce(1) { value, _ in value * 10 } }

    private static func digitCount(_ value: UInt128) -> Int {
        powersOfTen.firstIndex { $0 > value } ?? 39
    }
}

extension Quantity {
    func formatted(precision: Int) -> String {
        switch unit {
        case nil: return Self.format(value, digits: precision, minimumDigits: nil)
        case .percent: return Self.format(value, digits: precision, minimumDigits: nil) + "%"
        // 多种货币共用同一符号，结果统一显示代码。
        case .currency(let code):
            let digits = Currencies.digits(code)
            return Self.format(value, digits: digits.maximum, minimumDigits: digits.minimum) + " " + code
        }
    }

    /// `minimumDigits` 为 nil 时，整数省略小数部分，其他值补足到 `digits` 位。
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

struct Arithmetic {
    let rates: ExchangeRates?

    func apply(_ operation: Operator, _ lhs: Quantity, _ rhs: Quantity) throws(EvaluationError) -> Quantity {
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

    func convert(_ quantity: Quantity, to code: String) throws(EvaluationError) -> Quantity {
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

    private func aligned(_ lhs: Quantity, _ rhs: Quantity) throws(EvaluationError) -> (Decimal, Decimal, Unit?) {
        guard let leftUnit = lhs.unit else { return (lhs.value, rhs.value, rhs.unit) }
        guard let rightUnit = rhs.unit else { return (lhs.value, rhs.value, leftUnit) }
        guard leftUnit != rightUnit else { return (lhs.value, rhs.value, leftUnit) }
        guard case .currency(let code) = leftUnit, case .currency = rightUnit else { throw EvaluationError() }
        return (lhs.value, try convert(rhs, to: code).value, leftUnit)
    }

    /// 右侧百分比按左值计算增减额。两个百分比则直接相加减。
    private func add(_ lhs: Quantity, _ rhs: Quantity, negating: Bool) throws(EvaluationError) -> Quantity {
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

    private func multiply(_ lhs: Quantity, _ rhs: Quantity) throws(EvaluationError) -> Quantity {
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

    private func divide(_ lhs: Quantity, _ rhs: Quantity) throws(EvaluationError) -> Quantity {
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

    /// 先把百分比换成比例再乘方，`10%^2` 得 1%。
    private func power(_ lhs: Quantity, _ rhs: Quantity) throws(EvaluationError) -> Quantity {
        guard rhs.unit == nil else { throw EvaluationError() }
        guard lhs.unit != .percent else {
            let fraction = try power(Quantity(value: lhs.value.divided(by: 100), unit: nil), rhs)
            return Quantity(value: fraction.value.multiplied(by: 100), unit: .percent)
        }
        if Self.isInteger(rhs.value) {
            // 大整数转成 Double 会丢失奇偶性。若要支持更大的指数，需单独处理底数为 ±1 的情况。
            guard rhs.value.magnitude <= Decimal(Int64.max) else { throw EvaluationError() }
            let exponent = NSDecimalNumber(decimal: rhs.value).int64Value
            // 负指数先取倒数可保留精度，例如 `0.5^-100` 与 `2^100` 完全相等。
            let base = exponent < 0 ? Decimal(1).divided(by: lhs.value) : lhs.value
            return Quantity(value: Self.power(base, exponent.magnitude), unit: lhs.unit)
        }
        // 先用 Decimal 判断指数是否为整数，避免 Double 把接近整数的指数舍成整数。
        guard lhs.value >= 0 else { throw EvaluationError() }
        // 分数次幂保留 15 位有效数字以消除浮点噪声。精度要求更高时需改用十进制幂算法。
        let result = Foundation.pow(Self.double(lhs.value), Self.double(rhs.value))
        guard result.isFinite else { throw EvaluationError() }
        // 分数次幂小于 1e-100 时按零处理，见 docs/rules.md 第 14 节。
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

    /// 逐步调用 `multiplied(by:)`，避免 Foundation 的 pow 在指数越界时给出错误的有限值。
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
