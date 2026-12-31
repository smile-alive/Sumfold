import Foundation

public enum SyntaxCategory: Sendable, Hashable {
    /// 变量和 `sum` 共用高亮。
    case variable
    /// 包含紧贴数字的数量级。
    case number
    case currency
    case comment
    case header
}

public struct SyntaxSpan: Sendable, Hashable {
    /// 相对全文起点的 UTF-16 偏移。
    public var range: Range<Int>
    public var category: SyntaxCategory
}

/// 引擎只提供错误类型和参数，应用负责本地化。
public enum LineIssue: Sendable, Hashable {
    case cannotCalculate
    /// 归一化后第一个无法识别的词或字素。
    case unknownWord(String)
    /// 关键字和币种写法都不能用作变量名。
    case nameIsReserved(String)
    case nameStartsWithDigit(String)
    /// 混合金额和纯数字时，标出第一个纯数字行，行号从 1 开始。
    case sumMixesNumbers(line: Int)
}

public struct LineEvaluation: Sendable, Hashable {
    public var result: String?
    /// 未舍入的值，供整理格式核对。
    var value: Quantity?
    /// 有提示时 `result` 为 nil。
    public var issue: LineIssue?
    public var spans: [SyntaxSpan]
    /// 有提示的行可能不完整。
    public var symbols: [SymbolSpan]
    /// 仅直接使用 `sum` 的行算作汇总行。
    public var isAggregate: Bool
}

/// 运算符、正负号、`%`、括号、定义的 `=` 和 `in` 在原文中的位置，供整理格式使用，编辑区不着色。
public struct SymbolSpan: Sendable, Hashable {
    /// 相对全文起点的 UTF-16 偏移。
    public var range: Range<Int>
    public var kind: Symbol
}

public enum Symbol: Sendable, Hashable {
    case binaryOperator
    /// 出现在值的位置上的 `+` 或 `-`。
    case sign
    case percent
    case openParen
    case closeParen
    case equals
    case convert
}

public struct FileTotal: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case number
        case currency(String)
    }

    /// 排序和换算使用未舍入的值，避免二次舍入。
    public var value: Decimal
    public var kind: Kind

    public func formatted(precision: Int) -> String {
        let unit: Unit? = if case .currency(let code) = kind { .currency(code) } else { nil }
        return Quantity(value: value, unit: unit).formatted(precision: precision)
    }
}

/// 合计规则见 docs/rules.md 第 9 节。
public enum BillTotal: Sendable, Hashable {
    case empty
    case value(FileTotal)
    case cannotCalculate

    public var fileTotal: FileTotal? {
        if case .value(let total) = self { total } else { nil }
    }
}

public struct Evaluation: Sendable, Hashable {
    /// 按 LF 切分，每行一项。
    public var lines: [LineEvaluation]
    public var total: BillTotal
}

public enum Calculator {
    /// 同步计算整份账单。调用前用 `BillText.normalizingLineBreaks` 将换行统一为 LF。
    /// `precision` 只影响显示的小数位，不影响计算。跨币种运算需要 `rates`。
    /// 若常用账单的单次重算超过 1 ms，再按变量和 `sum` 的依赖缓存行结果。
    public static func evaluate(_ text: String, precision: Int = 2, rates: ExchangeRates? = nil) -> Evaluation {
        var text = text
        return text.withUTF8 { bytes in
            var evaluator = DocumentEvaluator(precision: precision, arithmetic: Arithmetic(rates: rates))
            var lineStart = 0
            while true {
                let lineEnd = bytes[lineStart...].firstIndex(of: 0x0A) ?? bytes.count
                evaluator.evaluateLine(UnsafeBufferPointer(rebasing: bytes[lineStart..<lineEnd]))
                guard lineEnd < bytes.count else { break }
                lineStart = lineEnd + 1
            }
            return evaluator.finish()
        }
    }

    /// 键盘栏上的币种写法：前置符号 `¥`，没有时用单字中文名 `円`，再没有用代码 `AED`。
    public static func keyboardMark(ofCurrency code: String) -> (text: String, isPrefix: Bool) {
        let currency = Currencies.table.first { $0.code == code }
        if let symbol = currency?.symbols.first { return (symbol, true) }
        if let name = currency?.chinese.first(where: { $0.count == 1 }) { return (name, false) }
        return (code, false)
    }

    /// `currency` 为 nil 时按纯数字格式化。
    public static func format(_ value: Decimal, currency: String?, precision: Int = 2) -> String {
        Quantity(value: value, unit: currency.map(Unit.currency)).formatted(precision: precision)
    }
}

private struct DocumentEvaluator {
    let precision: Int
    let arithmetic: Arithmetic

    private var variables = Variables()
    private var lines: [LineEvaluation] = []
    /// 空行和标题划分 `sum` 的范围。
    private var block = Block()
    private var bill = Block()
    private var utf16LineStart = 0

    /// 每个归一化字节都对应原文中的一个 UTF-16 偏移。
    private var bytes: [UInt8] = []
    private var utf16Offsets: [Int] = []
    private var tokens: [Token] = []
    private var spans: [RawSpan] = []
    private var symbols: [RawSymbol] = []

    init(precision: Int, arithmetic: Arithmetic) {
        self.precision = precision
        self.arithmetic = arithmetic
    }

    mutating func evaluateLine(_ line: UnsafeBufferPointer<UInt8>) {
        spans.removeAll(keepingCapacity: true)
        symbols.removeAll(keepingCapacity: true)
        let outcome = evaluate(line)
        let lineNumber = lines.count + 1
        // 跳过汇总行，避免重复计入小计。
        if let value = outcome.value, !outcome.isAggregate {
            block.add(value, name: outcome.name, line: lineNumber, arithmetic)
            bill.add(value, name: outcome.name, line: lineNumber, arithmetic)
        }
        if outcome.issue != nil {
            block.markError()
            bill.markError()
        }
        spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        lines.append(
            LineEvaluation(
                result: outcome.value?.formatted(precision: precision), value: outcome.value,
                issue: outcome.issue, spans: utf16Spans(), symbols: utf16Symbols(), isAggregate: outcome.isAggregate))
    }

    mutating func finish() -> Evaluation {
        switch bill.billValue(arithmetic) {
        case .empty:
            return Evaluation(lines: lines, total: .empty)
        case .issue:
            return Evaluation(lines: lines, total: .cannotCalculate)
        case .value(let value):
            let kind: FileTotal.Kind
            switch value.unit {
            case nil: kind = .number
            case .currency(let code): kind = .currency(code)
            case .percent: preconditionFailure("Block skips percentages")
            }
            return Evaluation(lines: lines, total: .value(FileTotal(value: value.value, kind: kind)))
        }
    }

    private struct Outcome {
        var value: Quantity?
        var issue: LineIssue?
        var isAggregate = false
        /// 定义行的变量名。
        var name: String?
    }

    private mutating func evaluate(_ line: UnsafeBufferPointer<UInt8>) -> Outcome {
        let commentStart = normalize(line)
        let codeEnd = commentStart ?? bytes.count
        if let commentStart {
            spans.append(RawSpan(range: commentStart..<bytes.count, category: .comment))
        }
        guard let first = bytes[..<codeEnd].firstIndex(where: { !Byte.isSpace($0) }) else {
            // 单独的注释行不打断 `sum`。
            if commentStart == nil { block = Block() }
            return Outcome()
        }
        if bytes[first] == UInt8(ascii: "#") {
            spans.append(RawSpan(range: first..<codeEnd, category: .header))
            block = Block()
            return Outcome()
        }
        return bytes.withUnsafeBufferPointer { all in
            evaluateExpression(UnsafeBufferPointer(rebasing: all[..<codeEnd]), from: first)
        }
    }

    /// 报错优先级见 docs/rules.md 第 10.4 节。
    private mutating func evaluateExpression(_ bytes: UnsafeBufferPointer<UInt8>, from first: Int) -> Outcome {
        var outcome = Outcome()
        var start = first
        var name: String?
        let equals = UInt8(ascii: "=")
        if let equalsIndex = bytes[first...].firstIndex(of: equals) {
            switch Self.definedName(bytes, first..<equalsIndex) {
            case .valid(let range):
                start = equalsIndex + 1
                // 定义格式不合法时保留同名变量的旧值。
                guard bytes[start...].contains(where: { !Byte.isSpace($0) }), !bytes[start...].contains(equals) else {
                    outcome.issue = .cannotCalculate
                    return outcome
                }
                name = Lexer.text(bytes, range)
                spans.append(RawSpan(range: range, category: .variable))
                symbols.append(RawSymbol(range: equalsIndex..<equalsIndex + 1, kind: .equals))
            case .reserved(let text):
                outcome.issue = .nameIsReserved(text)
                return outcome
            case .startsWithDigit(let text):
                outcome.issue = .nameStartsWithDigit(text)
                return outcome
            case .notAName:
                outcome.issue = .cannotCalculate
                return outcome
            }
        }

        let facts = Lexer.scan(
            bytes, from: start, variables: variables, sum: { [block, arithmetic] in block.sum(arithmetic) },
            tokens: &tokens, spans: &spans, symbols: &symbols)
        outcome.isAggregate = facts.usesSum
        if let word = facts.unknown {
            outcome.issue = .unknownWord(word)
        } else if let issue = facts.sumIssue {
            outcome.issue = issue
        } else if facts.broken {
            outcome.issue = .cannotCalculate
        } else if facts.emptySum {
            // 空 `sum` 只有单独成行时才不报错。
            if name != nil || tokens.count != 1 { outcome.issue = .cannotCalculate }
        } else {
            var parser = Parser(tokens: tokens, arithmetic: arithmetic)
            // 阻止非有限值进入变量和合计。
            if let value = try? parser.parse(), value.value.isFinite {
                outcome.value = value
            } else {
                outcome.issue = .cannotCalculate
            }
        }
        // 合法定义的右侧即使计算失败，也要覆盖同名变量的旧值。
        if let name { variables.set(name, to: outcome.value) }
        outcome.name = name
        return outcome
    }

    /// 保留注释原文，返回注释在归一化字节中的起点。
    private mutating func normalize(_ line: UnsafeBufferPointer<UInt8>) -> Int? {
        bytes.removeAll(keepingCapacity: true)
        utf16Offsets.removeAll(keepingCapacity: true)
        let comment = Self.commentStart(line)
        var normalizedComment: Int?
        var offset = utf16LineStart
        var index = 0
        while index < line.count {
            if index == comment { normalizedComment = bytes.count }
            let lead = line[index]
            let length = min(Byte.scalarLength(lead), line.count - index)
            let replacement: UInt8? =
                if comment.map({ index >= $0 }) ?? false || length == 1 {
                    nil
                } else if length == 2, lead == 0xC2, line[index + 1] == 0xA0 {
                    0x20
                } else if length == 3, Self.isFullWidthSpace(line[index], line[index + 1], line[index + 2]) {
                    0x20
                } else if length == 3, lead == 0xEF, line[index + 1] == 0xBC, Self.fullWidth.contains(line[index + 2]) {
                    line[index + 2] - 0x60
                } else if length == 3, lead == 0xE2, line[index + 1] == 0x88, line[index + 2] == 0x92 {
                    // 复制的金额可能使用排版减号 U+2212。
                    UInt8(ascii: "-")
                } else {
                    nil
                }
            if let replacement {
                bytes.append(replacement)
                utf16Offsets.append(offset)
            } else if length == 3, lead == 0xEF, line[index + 1] == 0xBF, line[index + 2] == 0xA5,
                comment.map({ index < $0 }) ?? true
            {
                bytes.append(contentsOf: [0xC2, 0xA5])
                utf16Offsets.append(contentsOf: [offset, offset])
            } else {
                for byte in line[index..<index + length] {
                    bytes.append(byte)
                    utf16Offsets.append(offset)
                }
            }
            // 四字节序列在 UTF-16 里是一对代理项。
            offset += length == 4 ? 2 : 1
            index += length
        }
        utf16Offsets.append(offset)
        utf16LineStart = offset + 1
        return normalizedComment
    }

    /// `//` 仅在行首或空白后开始注释，避免把 `5//2` 算成 5。
    private static func commentStart(_ line: UnsafeBufferPointer<UInt8>) -> Int? {
        var index = 0
        while index + 1 < line.count {
            if line[index] == UInt8(ascii: "/"), line[index + 1] == UInt8(ascii: "/"),
                index == 0 || Byte.isSpace(line[index - 1])
                    || (index >= 2 && line[index - 2] == 0xC2 && line[index - 1] == 0xA0)
                    || (index >= 3 && isFullWidthSpace(line[index - 3], line[index - 2], line[index - 1]))
            {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func isFullWidthSpace(_ lead: UInt8, _ second: UInt8, _ third: UInt8) -> Bool {
        lead == 0xE3 && second == 0x80 && third == 0x80
    }

    /// 这些全角字符的 UTF-8 末字节减去 0x60 即为对应的 ASCII 码。范围见 docs/rules.md 第 1.6 节。
    private static let fullWidth: Set<UInt8> = [
        0x84, 0x85, 0x88, 0x89, 0x8A, 0x8B, 0x8C, 0x8D, 0x8E, 0x8F, 0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97,
        0x98,
        0x99, 0x9A, 0x9D,
    ]

    private enum DefinedName {
        case valid(Range<Int>)
        case reserved(String)
        case startsWithDigit(String)
        case notAName
    }

    /// 先查保留字，因为 `HK$` 和 `Chinese Yuan` 等写法跨越词边界。
    private static func definedName(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> DefinedName {
        guard let first = range.first(where: { !Byte.isSpace(bytes[$0]) }),
            let last = range.last(where: { !Byte.isSpace(bytes[$0]) })
        else { return .notAName }
        let trimmed = first..<last + 1
        if Lexer.equalsIgnoringCase(bytes, trimmed, "sum") || Lexer.equalsIgnoringCase(bytes, trimmed, "in")
            || Lexer.isCurrency(bytes, trimmed)
        {
            return .reserved(Lexer.text(bytes, trimmed))
        }
        guard Lexer.wordEnd(bytes, from: first) == last + 1 else { return .notAName }
        if Byte.isDigit(bytes[first]) { return .startsWithDigit(Lexer.text(bytes, trimmed)) }
        return .valid(trimmed)
    }

    private func utf16Spans() -> [SyntaxSpan] {
        spans.map { SyntaxSpan(range: utf16Range($0.range), category: $0.category) }
    }

    private func utf16Symbols() -> [SymbolSpan] {
        symbols.map { SymbolSpan(range: utf16Range($0.range), kind: $0.kind) }
    }

    private func utf16Range(_ range: Range<Int>) -> Range<Int> {
        utf16Offsets[range.lowerBound]..<utf16Offsets[range.upperBound]
    }
}

/// 一段或整份账单里计入合计的行。同名变量只算最后一次定义。
private struct Block {
    private struct Entry {
        var value: Quantity
        var line: Int
    }

    /// 被同名定义取代的行是 nil。
    private var entries: [Entry?] = []
    private var definitions: [String: Int] = [:]
    /// 逐行累加，避免每次遇到 `sum` 都重扫整段。有行被取代后是 nil，取值时再重加。
    /// 已知限制：被取代之后，同一段里每个 `sum` 都要重加一遍。常用账单因此超出性能预算时再缓存。
    private var tally: Tally? = Tally()
    /// 任一行报错都会使整段汇总失败，避免漏算。被取代的行报错也算。
    private var hasError = false

    mutating func add(_ value: Quantity, name: String?, line: Int, _ arithmetic: Arithmetic) {
        if let name, let replaced = definitions.updateValue(entries.count, forKey: name) {
            entries[replaced] = nil
            tally = nil
        }
        entries.append(Entry(value: value, line: line))
        tally?.add(value, line: line, arithmetic)
    }

    mutating func markError() {
        hasError = true
    }

    func sum(_ arithmetic: Arithmetic) -> SumValue {
        hasError ? .issue(.cannotCalculate) : currentTally(arithmetic).sum
    }

    func billValue(_ arithmetic: Arithmetic) -> SumValue {
        hasError ? .issue(.cannotCalculate) : currentTally(arithmetic).total
    }

    private func currentTally(_ arithmetic: Arithmetic) -> Tally {
        if let tally { return tally }
        var tally = Tally()
        for case let entry? in entries { tally.add(entry.value, line: entry.line, arithmetic) }
        return tally
    }
}

/// 首个金额决定合计币种。
private struct Tally {
    private var amounts: Quantity?
    private var numbers: Quantity?
    private var firstNumberLine: Int?
    private var hasAmounts = false
    /// 分开记录两种累加错误。有金额时，纯数字溢出不影响账单合计。
    private var amountsFailed = false
    private var numbersFailed = false

    mutating func add(_ value: Quantity, line: Int, _ arithmetic: Arithmetic) {
        switch value.unit {
        case .percent:
            return
        case .currency:
            hasAmounts = true
            guard !amountsFailed else { return }
            do {
                amounts = try amounts.map { try arithmetic.apply(.add, $0, value) } ?? value
            } catch {
                amountsFailed = true
            }
        case nil:
            firstNumberLine = firstNumberLine ?? line
            guard !numbersFailed else { return }
            do {
                numbers = try numbers.map { try arithmetic.apply(.add, $0, value) } ?? value
            } catch {
                numbersFailed = true
            }
        }
    }

    /// 账单允许混合金额和纯数字，`sum` 不允许。
    var sum: SumValue {
        if hasAmounts, let firstNumberLine { return .issue(.sumMixesNumbers(line: firstNumberLine)) }
        return total
    }

    var total: SumValue {
        let (value, failed) = hasAmounts ? (amounts, amountsFailed) : (numbers, numbersFailed)
        if failed { return .issue(.cannotCalculate) }
        return value.map(SumValue.value) ?? .empty
    }
}
