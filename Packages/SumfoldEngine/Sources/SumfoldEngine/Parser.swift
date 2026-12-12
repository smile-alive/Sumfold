/// 边解析边求值的 Pratt 解析器。一行必须正好是一个算式：两个值相邻、缺操作数、括号不成对、`in` 左边没有值都抛错，不猜用户的意思。
/// 运算顺序按数学惯例：`^` 从右往左结合，比正负号先算（`-2^2` = -4，`2^3^2` = 512）。
struct Parser {
    private let tokens: [Token]
    private let arithmetic: Arithmetic
    private var position = 0
    private var depth = 0

    /// `in` 最松，换算它左边的整个表达式。
    private static let convertPower = 1
    /// 正负号低于 `^`、高于乘除：`-2^2` 是 -(2^2)，`-2 * 3` 是 (-2) * 3。
    private static let signPower = Operator.multiply.bindingPower
    /// `%` 附着在紧挨着的值上。
    private static let percentPower = Operator.power.bindingPower + 1
    /// 每个 `(`、正负号和运算符的右边多嵌套一层 `expression`，顶层不算。不设上限的话，粘贴一行连字符或括号会栈溢出，
    /// 后台任务只有 512 KB 栈；debug 构建下 `1+1*(` 嵌套约 50 层（每层三次递归）就会溢出，所以运算符的右边也要计层。
    /// 手写的表达式不会嵌套这么深。
    private static let maximumDepth = 64

    init(tokens: [Token], arithmetic: Arithmetic) {
        self.tokens = tokens
        self.arithmetic = arithmetic
    }

    /// 整行的值。没吃完的词法单元（`10 20` 的 `20`、多余的 `)`）让整行算不出。
    mutating func parse() throws -> Quantity {
        let value = try expression(0)
        guard position == tokens.count else { throw EvaluationError() }
        return value
    }

    private mutating func expression(_ minimumPower: Int) throws -> Quantity {
        depth += 1
        defer { depth -= 1 }
        // 顶层的 `expression` 是第 1 层，不计入上限。
        guard depth <= Self.maximumDepth + 1 else { throw EvaluationError() }
        var lhs = try prefix()
        while position < tokens.count {
            switch tokens[position] {
            case .op(let op):
                let power = op.bindingPower
                guard power > minimumPower else { return lhs }
                position += 1
                // `^` 右结合：右边用低一级的紧密度，后面的 `^` 归右边。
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

    private mutating func prefix() throws -> Quantity {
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
            // 行首、运算符后和 `(` 后的 `+`、`-` 是正负号，不看空白：`10 -5` 是减法，`- 5` 是 -5。
            position += 1
            let operand = try expression(Self.signPower)
            return op == .subtract ? Quantity(value: -operand.value, unit: operand.unit) : operand
        case .op, .percent, .convert, .rightParen:
            // 缺左操作数。
            throw EvaluationError()
        }
    }
}
