/// Pratt 解析器在解析时求值，每行必须恰好包含一个完整表达式。
struct Parser {
    private let tokens: [Token]
    private let arithmetic: Arithmetic
    private var position = 0
    private var depth = 0

    /// `in` 优先级最低，换算左侧整个表达式。
    private static let convertPower = 1
    /// 正负号的优先级低于乘方，高于乘除。
    private static let signPower = Operator.multiply.bindingPower
    private static let percentPower = Operator.power.bindingPower + 1
    /// 限制递归深度，防止粘贴长算式时后台线程栈溢出。括号、正负号和右操作数都占一层。
    private static let maximumDepth = 64

    init(tokens: [Token], arithmetic: Arithmetic) {
        self.tokens = tokens
        self.arithmetic = arithmetic
    }

    mutating func parse() throws(EvaluationError) -> Quantity {
        let value = try expression(0)
        guard position == tokens.count else { throw EvaluationError() }
        return value
    }

    private mutating func expression(_ minimumPower: Int) throws(EvaluationError) -> Quantity {
        depth += 1
        defer { depth -= 1 }
        // 顶层调用不计入嵌套深度。
        guard depth <= Self.maximumDepth + 1 else { throw EvaluationError() }
        var lhs = try prefix()
        while position < tokens.count {
            switch tokens[position] {
            case .op(let op):
                let power = op.bindingPower
                guard power > minimumPower else { return lhs }
                position += 1
                // 降低右侧的优先级门槛，让连续乘方从右结合。
                let rhs = try expression(op == .power ? power - 1 : power)
                lhs = try arithmetic.apply(op, lhs, rhs)
            case .percent:
                guard Self.percentPower > minimumPower else { return lhs }
                guard lhs.unit == nil else { throw EvaluationError() }
                position += 1
                lhs = Quantity(value: lhs.value, unit: .percent)
            case .convert(let code):
                guard Self.convertPower > minimumPower else { return lhs }
                position += 1
                lhs = try arithmetic.convert(lhs, to: code)
            case .value, .leftParen, .rightParen:
                return lhs
            }
        }
        return lhs
    }

    private mutating func prefix() throws(EvaluationError) -> Quantity {
        guard position < tokens.count else { throw EvaluationError() }
        switch tokens[position] {
        case .value(let value):
            position += 1
            return value
        case .leftParen:
            position += 1
            let inner = try expression(0)
            guard position < tokens.count, case .rightParen = tokens[position] else { throw EvaluationError() }
            position += 1
            return inner
        case .op(let op) where op == .add || op == .subtract:
            position += 1
            let operand = try expression(Self.signPower)
            return op == .subtract ? Quantity(value: -operand.value, unit: operand.unit) : operand
        case .op, .percent, .convert, .rightParen:
            throw EvaluationError()
        }
    }
}
