import Foundation

/// 高亮的语法角色。结果不是片段，来自 `LineEvaluation.result`。
public enum SyntaxCategory: Sendable, Hashable {
    /// 变量和 `sum`，同一种颜色。
    case variable
    /// 数字，连同紧贴的数量级（`2k`、`3.5万`）。
    case number
    case currency
    /// `//` 注释。
    case comment
    /// `# ` 标题。
    case header
}

public struct SyntaxSpan: Sendable, Hashable {
    /// 在整段文本里的 UTF-16 偏移，`NSRange` 和 `NSTextView` 用的单位。
    public var range: Range<Int>
    public var category: SyntaxCategory
}

/// 结果栏代替结果显示的提示。引擎只给类型和参数，文案由 app 按 case 本地化。
public enum LineIssue: Sendable, Hashable {
    /// 东西都认得出，但结构不对或算不出：两个值相邻、缺操作数、括号不成对、除以 0、缺汇率、`sum` 的范围里有报错的行。
    case cannotCalculate
    /// 行里第一个认不出的东西：一整段词（`kg`、`午饭`），或者一个不是词字符的字符（`:`、`&`）。关联值是换成半角之后的原文。
    case unknownWord(String)
    /// 用保留字当变量名：关键字 `sum`、`in`，或者正好是一个币种写法（`$`、`USD`、`元`、`dollar`、`usd`）。关联值是这个名字。
    case nameIsReserved(String)
    /// 变量名以数字开头，关联值是这个名字。
    case nameStartsWithDigit(String)
    /// `sum` 的范围里既有金额又有纯数字，关联值是第一个纯数字行的行号，从 1 开始。
    case sumMixesNumbers(line: Int)
}

public struct LineEvaluation: Sendable, Hashable {
    /// 结果栏显示的文字；没有结果时为 nil。
    public var result: String?
    /// 有提示时 `result` 为 nil。
    public var issue: LineIssue?
    /// 按文本顺序。
    public var spans: [SyntaxSpan]
    /// 这一行用了 `sum`，结果栏用粗体显示。
    public var isAggregate: Bool
}

/// 账单的值（docs/rules.md 第 9 节）：有金额行时是全部金额行之和，否则是全部纯数字行之和。
public struct FileTotal: Sendable, Hashable {
    /// 合计是哪种值，决定文件夹合计怎么用它。
    public enum Kind: Sendable, Hashable {
        case number
        /// ISO 4217 代码，`ExchangeRates.convert` 接受的形式。
        case currency(String)
    }

    public var result: String
    /// `result` 背后未舍入的值，合计相加时不会二次舍入。
    public var value: Decimal
    public var kind: Kind
}

public struct Evaluation: Sendable, Hashable {
    /// 按 LF 切分，每行一项。
    public var lines: [LineEvaluation]
    /// 账单的值；账单里有报错的行、加总缺汇率，或没有可加的行时为 nil。
    public var total: FileTotal?
    /// 账单没有值是因为算不出：有报错的行，或金额换算缺汇率。合计栏这时显示「无法计算」；没有可加的行时为 false。
    public var totalCannotCalculate: Bool
}

public enum Calculator {
    /// 计算整个文件。纯同步，没有共享状态，主 actor 和后台任务都能调用。
    ///
    /// shortcut: 每次调用都算整篇。release 构建 100 行约 0.2 ms、1000 行约 2.3 ms，所以单次编辑 1 ms 的预算能撑到约 450 行；
    /// 这么长的账单常见以后，加按行缓存，只重算依赖被改行的行（变量、`sum` 范围）。
    ///
    /// - Parameters:
    ///   - text: 只用 LF 换行。文件和粘贴的文本先过 `BillText.normalizingLineBreaks`，编辑器的 text storage 和它保持一致：
    ///     留下的 CR、U+2028 或 U+2029 在编辑器里换行、在这里不换行，后面每个结果都会错开一行。
    ///   - precision: 纯数字和百分比的小数位，设置里是 0 到 10。货币按 ISO 4217 的小数位，不受它影响。
    ///   - rates: 只有不同币种之间换算才需要；没有汇率时这些行显示「无法计算」。
    ///   - symbolPosition: 货币符号写在数字前面还是后面。
    public static func evaluate(
        _ text: String, precision: Int = 2, rates: ExchangeRates? = nil,
        symbolPosition: CurrencySymbolPosition = .before
    ) -> Evaluation {
        var text = text
        return text.withUTF8 { bytes in
            var evaluator = DocumentEvaluator(
                precision: precision, symbolPosition: symbolPosition, arithmetic: Arithmetic(rates: rates))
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

    /// 按结果栏的格式显示一个值，给 app 自己加出来的合计用，比如显示币种的文件夹合计。
    ///
    /// - Parameters:
    ///   - currency: ISO 4217 代码；nil 是纯数字。
    ///   - precision: 只作用于纯数字。
    ///   - symbolPosition: 货币符号写在数字前面还是后面。
    public static func format(
        _ value: Decimal, currency: String?, precision: Int = 2, symbolPosition: CurrencySymbolPosition = .before
    ) -> String {
        Quantity(value: value, unit: currency.map(Unit.currency))
            .formatted(precision: precision, symbolPosition: symbolPosition)
    }
}

private struct DocumentEvaluator {
    let precision: Int
    let symbolPosition: CurrencySymbolPosition
    let arithmetic: Arithmetic

    private var variables = Variables()
    private var lines: [LineEvaluation] = []
    /// `sum` 统计的范围；空行和标题行开始新的一段，只有注释的行不算空行。
    private var block = Block()
    /// 账单的值按和 `sum` 一样的规则累加整篇，不分段。
    private var bill = Block()
    /// 当前行在整段文本里的 UTF-16 偏移。
    private var utf16LineStart = 0

    /// 当前行换掉全角字符后的字节，偏移和 `utf16Offsets` 一一对应。
    private var bytes: [UInt8] = []
    private var utf16Offsets: [Int] = []
    private var tokens: [Token] = []
    private var spans: [RawSpan] = []

    init(precision: Int, symbolPosition: CurrencySymbolPosition, arithmetic: Arithmetic) {
        self.precision = precision
        self.symbolPosition = symbolPosition
        self.arithmetic = arithmetic
    }

    mutating func evaluateLine(_ line: UnsafeBufferPointer<UInt8>) {
        spans.removeAll(keepingCapacity: true)
        let outcome = evaluate(line)
        let lineNumber = lines.count + 1
        // `sum` 行不计入后面的 `sum`，也不计入账单的值，否则小计会重复计算。
        if let value = outcome.value, !outcome.isAggregate {
            block.add(value, line: lineNumber, arithmetic)
            bill.add(value, line: lineNumber, arithmetic)
        }
        if outcome.issue != nil {
            block.markError()
            bill.markError()
        }
        spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        lines.append(
            LineEvaluation(
                result: outcome.value?.formatted(precision: precision, symbolPosition: symbolPosition),
                issue: outcome.issue, spans: utf16Spans(), isAggregate: outcome.isAggregate))
    }

    mutating func finish() -> Evaluation {
        switch bill.billValue {
        case .empty:
            return Evaluation(lines: lines, total: nil, totalCannotCalculate: false)
        case .issue:
            return Evaluation(lines: lines, total: nil, totalCannotCalculate: true)
        case .value(let value):
            let kind: FileTotal.Kind
            switch value.unit {
            case nil: kind = .number
            case .currency(let code): kind = .currency(code)
            case .percent: preconditionFailure("Block skips percentages")
            }
            return Evaluation(
                lines: lines,
                total: FileTotal(
                    result: value.formatted(precision: precision, symbolPosition: symbolPosition), value: value.value,
                    kind: kind),
                totalCannotCalculate: false)
        }
    }

    private struct Outcome {
        var value: Quantity?
        var issue: LineIssue?
        var isAggregate = false
    }

    private mutating func evaluate(_ line: UnsafeBufferPointer<UInt8>) -> Outcome {
        let commentStart = normalize(line)
        let codeEnd = commentStart ?? bytes.count
        if let commentStart {
            spans.append(RawSpan(range: commentStart..<bytes.count, category: .comment))
        }
        guard let first = bytes[..<codeEnd].firstIndex(where: { !Byte.isSpace($0) }) else {
            // 只有注释的行等于这一行不存在，不结束统计范围：注释掉一行只是去掉这一行，不会把一段切成两段。
            if commentStart == nil { block = Block() }
            return Outcome()
        }
        // `# ` 或单独的 `#`，和 BillText.title 去掉的标题一致；`#标题` 不是标题。
        if bytes[first..<codeEnd].starts(with: Self.headerMark)
            || bytes[first..<codeEnd].elementsEqual(Self.headerMark.prefix(1))
        {
            // 行尾注释照常是注释色，标题色只到注释前。
            spans.append(RawSpan(range: first..<codeEnd, category: .header))
            block = Block()
            return Outcome()
        }
        return bytes.withUnsafeBufferPointer { all in
            evaluateExpression(UnsafeBufferPointer(rebasing: all[..<codeEnd]), from: first)
        }
    }

    /// 算式或定义。报错按 docs/rules.md 10.4 的检查顺序取第一个：定义的形状、不认识、`sum` 的报错、结构和运算。
    private mutating func evaluateExpression(_ bytes: UnsafeBufferPointer<UInt8>, from first: Int) -> Outcome {
        var outcome = Outcome()
        var start = first
        var name: String?
        let equals = UInt8(ascii: "=")
        if let equalsIndex = bytes[first...].firstIndex(of: equals) {
            switch Self.definedName(bytes, first..<equalsIndex) {
            case .valid(let range):
                start = equalsIndex + 1
                // 右边为空，或右边还有 `=`（`数量=2 单价=¥30`）：形状不合法，不定义也不改动这个名字。
                guard bytes[start...].contains(where: { !Byte.isSpace($0) }), !bytes[start...].contains(equals) else {
                    outcome.issue = .cannotCalculate
                    return outcome
                }
                name = Lexer.text(bytes, range)
                spans.append(RawSpan(range: range, category: .variable))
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
            bytes, from: start, variables: variables, sum: block.sum, tokens: &tokens, spans: &spans)
        outcome.isAggregate = facts.usesSum
        if let word = facts.unknown {
            outcome.issue = .unknownWord(word)
        } else if let issue = facts.sumIssue {
            outcome.issue = issue
        } else if facts.broken {
            outcome.issue = .cannotCalculate
        } else if facts.emptySum {
            // 空 `sum` 没有值：单独一行的 `sum` 没有结果也不报错，拿它运算、换算或定义都算不出。
            if name != nil || tokens.count != 1 { outcome.issue = .cannotCalculate }
        } else {
            var parser = Parser(tokens: tokens, arithmetic: arithmetic)
            // Arithmetic 在产生 NaN 的地方已经拒绝它；这里防止其他路径显示 `-NaN`，或把它带进变量、`sum` 和账单的值。
            if let value = try? parser.parse(), value.value.isFinite {
                outcome.value = value
            } else {
                outcome.issue = .cannotCalculate
            }
        }
        // 定义行报错时名字仍指向这一次定义，引用它的行报 无法计算，不会用上更早的值。
        if let name { variables.set(name, to: outcome.value) }
        return outcome
    }

    /// 把这一行复制到 `bytes`：NBSP 和全角空格换成 ASCII 空格，`：＝（）＋－％＊／＄，．` 和全角数字换成半角，`−` 换成 `-`，
    /// `￥` 换成 `¥`，同时记下每个字节在整段文本里的 UTF-16 偏移。注释照原样复制，返回注释在 `bytes` 里的起点。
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
                    // 银行流水和网页复制来的负数常用 U+2212 减号，当成别的字符的话退款没法写成负数。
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

    /// 行首或空白后面的 `//`。前面不是空白的 `//` 不是注释，`5//2` 因此不会悄悄得 5。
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

    /// 全角空格 U+3000。
    private static func isFullWidthSpace(_ lead: UInt8, _ second: UInt8, _ third: UInt8) -> Bool {
        lead == 0xE3 && second == 0x80 && third == 0x80
    }

    /// U+FF04 `＄`、U+FF05 `％`、U+FF08 `（`、U+FF09 `）`、U+FF0A `＊`、U+FF0B `＋`、U+FF0C `，`、U+FF0D `－`、U+FF0E `．`、
    /// U+FF0F `／`、U+FF10 到 U+FF19 `０` 到 `９`、U+FF1A `：`、U+FF1D `＝` 的末字节，减 0x60 是对应的 ASCII。中文输入法下
    /// 这些很常见，不归一的话 `¥1，000` 写不出千分位。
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

    /// `=` 左边能不能当变量名：去掉首尾空白后不是保留字（`sum`、`in`、币种写法），是单个词（字母、中文、数字、`_`），
    /// 不以数字开头。保留字先查，因为 `$`、`HK$`、`Chinese Yuan` 这些币种写法不是单个词。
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

    /// 把这一行的片段换成整段文本里的 UTF-16 偏移。
    private func utf16Spans() -> [SyntaxSpan] {
        spans.map { span in
            SyntaxSpan(
                range: utf16Offsets[span.range.lowerBound]..<utf16Offsets[span.range.upperBound],
                category: span.category)
        }
    }

    private static let headerMark = Array("# ".utf8)
}

/// 当前这一段的结果，随行到来从上往下累加，金额的币种因此是最上面那个金额行的。每行累加一次，`sum` 是常数时间；
/// 每个 `sum` 行都重新累加整段的话，长段落会变成平方复杂度。结果是百分比的行不计入。账单的值用一个不分段的实例累加整篇。
private struct Block {
    private var amounts: Quantity?
    private var numbers: Quantity?
    /// 第一个纯数字行的行号，从 1 开始。
    private var firstNumberLine: Int?
    private var hasAmounts = false
    /// 有一笔金额或一个数加不进来，比如没有汇率的另一种货币。那一行照常显示；这一段之后的 `sum` 都算不出。
    private var failed = false
    /// 这一段有报错的行。跳过它会让 `sum` 悄悄少算，所以之后的 `sum` 都算不出。
    private var hasError = false

    mutating func add(_ value: Quantity, line: Int, _ arithmetic: Arithmetic) {
        do {
            switch value.unit {
            case .percent:
                return
            case .currency:
                hasAmounts = true
                guard !failed else { return }
                amounts = try amounts.map { try arithmetic.apply(.add, $0, value) } ?? value
            case nil:
                firstNumberLine = firstNumberLine ?? line
                guard !failed else { return }
                numbers = try numbers.map { try arithmetic.apply(.add, $0, value) } ?? value
            }
        } catch {
            failed = true
        }
    }

    mutating func markError() {
        hasError = true
    }

    var sum: SumValue {
        if hasError { return .issue(.cannotCalculate) }
        if hasAmounts, let firstNumberLine { return .issue(.sumMixesNumbers(line: firstNumberLine)) }
        if failed { return .issue(.cannotCalculate) }
        if let total = amounts ?? numbers { return .value(total) }
        return .empty
    }

    /// 账单的值（docs/rules.md 第 9 节）：和 `sum` 不同，金额和纯数字可以同在，有金额时纯数字不计入。
    var billValue: SumValue {
        if hasError || failed { return .issue(.cannotCalculate) }
        if let total = amounts ?? numbers { return .value(total) }
        return .empty
    }
}
