import Foundation

/// 只调整空白，并把 `in` 写成小写。调整空白的位置是运算符、括号、`%`、`=` 和 `in` 两边，金额里币种和数字之间，
/// `#` 和 `//` 之后，以及行尾。变量、标题、注释内容和报错的行保持原文。
/// 记号的位置和种类来自计算时的扫描，这里只决定空白。
public enum BillFormatter {
    /// `line` 为 nil 时整理全文，否则只整理这一行（从 0 开始）。
    /// `evaluation` 是调用方已算好的 `text` 的结果，传入可省去一次计算。
    /// 整理后重算，任何一行的结果、提示或合计有变化就整篇保留原文。
    /// 规则本身不改变含义，测试覆盖了这一点。因此 Debug 构建下出现变化时触发断言。
    public static func format(
        _ text: String, line: Int? = nil, precision: Int = 2, rates: ExchangeRates? = nil,
        evaluation: Evaluation? = nil
    )
        -> String
    {
        let original = evaluation ?? Calculator.evaluate(text, precision: precision, rates: rates)
        let lines = split(text)
        let candidates = candidateLines(lines, original, only: line)
        guard candidates != lines else { return text }
        let formatted = join(candidates)
        guard Outcome(Calculator.evaluate(formatted, precision: precision, rates: rates)) == Outcome(original) else {
            assertionFailure("Formatting changed the results of: \(text)")
            return text
        }
        return formatted
    }

    /// 把 `#老六` 整理成 `# 老六`。记号后已有空白、到了行尾，或紧跟同一字符（`##`、`///`）时不动。
    /// `#//餐饮` 也不动：补空格后 `//` 前面是空白，标题文字会变成注释。
    private static func spacing(_ line: [UInt16], after start: Int?, mark: Int) -> [UInt16] {
        guard let start, start + mark < line.count else { return line }
        let next = line[start + mark]
        guard !Byte.isSpace(utf16: next), next != line[start], !line[(start + mark)...].starts(with: "//".utf16)
        else { return line }
        var line = line
        line.insert(0x20, at: start + mark)
        return line
    }

    /// 未经重算校验的整理结果，供测试确认规则本身不改变含义。
    package static func candidate(_ text: String, precision: Int = 2, rates: ExchangeRates? = nil) -> String {
        let lines = split(text)
        return join(candidateLines(lines, Calculator.evaluate(text, precision: precision, rates: rates), only: nil))
    }

    private struct Outcome: Equatable {
        var lines: [LineOutcome]
        var total: BillTotal

        struct LineOutcome: Equatable {
            var result: String?
            var issue: LineIssue?
            var isAggregate: Bool
        }

        init(_ evaluation: Evaluation) {
            lines = evaluation.lines.map {
                LineOutcome(result: $0.result, issue: $0.issue, isAggregate: $0.isAggregate)
            }
            total = evaluation.total
        }
    }

    private static func split(_ text: String) -> [[UInt16]] {
        Array(text.utf16).split(separator: 0x0A, omittingEmptySubsequences: false).map(Array.init)
    }

    private static func join(_ lines: [[UInt16]]) -> String {
        String(decoding: Array(lines.joined(separator: [0x0A])), as: UTF16.self)
    }

    private static func candidateLines(_ lines: [[UInt16]], _ evaluation: Evaluation, only: Int?) -> [[UInt16]] {
        precondition(lines.count == evaluation.lines.count, "the calculator splits lines on LF")
        var start = 0
        var result = lines
        for (index, source) in lines.enumerated() {
            defer { start += source.count + 1 }
            guard only == nil || only == index else { continue }
            result[index] = formatLine(source, start: start, evaluation.lines[index]) ?? source
        }
        return result
    }

    // MARK: One line

    /// 一个符号，或者一个值：金额、变量或 `sum`。`gaps` 是金额里币种和数字之间的空白。
    private struct Piece {
        enum Kind {
            case value(gaps: [Range<Int>])
            case symbol(Symbol)
        }

        var range: Range<Int>
        var kind: Kind
    }

    /// 返回 nil 表示保留原文。
    private static func formatLine(_ source: [UInt16], start: Int, _ evaluation: LineEvaluation) -> [UInt16]? {
        guard evaluation.issue == nil else { return nil }
        func local(_ range: Range<Int>) -> Range<Int> { range.lowerBound - start..<range.upperBound - start }
        let commentStart = evaluation.spans.first { $0.category == .comment }.map { local($0.range).lowerBound }
        let values = mergedValues(
            evaluation.spans.filter { $0.category != .comment }.map { (local($0.range), $0.category) }, in: source)
        let symbols = evaluation.symbols.map { Piece(range: local($0.range), kind: .symbol($0.kind)) }
        let pieces = (values + symbols).sorted { $0.range.lowerBound < $1.range.lowerBound }
        // 空行、标题和单独的注释没有可整理的算式。
        guard evaluation.result != nil, let first = pieces.first else {
            let headerStart = evaluation.spans.first { $0.category == .header }.map { local($0.range).lowerBound }
            // 先处理靠后的注释，再处理标题。顺序反过来时，前面插入的空格会让 `commentStart` 失效。
            let commented = spacing(trimmingTrailingSpace(source), after: commentStart, mark: 2)
            return spacing(commented, after: headerStart, mark: 1)
        }
        // 无报错的行里，记号之间只有空白。出现别的字符说明扫描漏记了记号，保守地保留原文。
        var position = 0
        for piece in pieces {
            guard isBlank(source[position..<piece.range.lowerBound]) else { return nil }
            position = piece.range.upperBound
        }
        guard isBlank(source[position..<(commentStart ?? source.count)]) else { return nil }

        var output = Array(source[..<first.range.lowerBound])
        for (offset, piece) in pieces.enumerated() {
            if offset > 0 {
                let previous = pieces[offset - 1]
                let hadSpace = previous.range.upperBound < piece.range.lowerBound
                if needsSpace(between: previous.kind, and: piece.kind, hadSpace: hadSpace) { output.append(0x20) }
            }
            switch piece.kind {
            case .value(let gaps): output += emit(piece.range, gaps: gaps, from: source)
            case .symbol(.convert): output += Array("in".utf16)
            case .symbol: output += source[piece.range]
            }
        }
        if let commentStart {
            output.append(0x20)
            output += spacing(trimmingTrailingSpace(Array(source[commentStart...])), after: 0, mark: 2)
        }
        return output
    }

    /// 金额的币种和数字合成一个值，记下两者之间的空白。扫描结果已按位置排好。
    private static func mergedValues(_ spans: [(Range<Int>, SyntaxCategory)], in source: [UInt16]) -> [Piece] {
        var values: [(piece: Piece, category: SyntaxCategory)] = []
        for (range, category) in spans {
            if let last = values.last, case .value(let gaps) = last.piece.kind, isAmountPart(last.category),
                isAmountPart(category), last.category != category,
                isBlank(source[last.piece.range.upperBound..<range.lowerBound])
            {
                let gap = last.piece.range.upperBound..<range.lowerBound
                values[values.count - 1] = (
                    Piece(range: last.piece.range.lowerBound..<range.upperBound, kind: .value(gaps: gaps + [gap])),
                    category
                )
            } else {
                values.append((Piece(range: range, kind: .value(gaps: [])), category))
            }
        }
        return values.map(\.piece)
    }

    /// 币种当作单位紧贴数字，`100 USD`、`$ 5` 去掉空白。空白前是字母时保留空白。
    /// 因为 `USD 100`、`5k USD` 连起来会成为一个词，`美元 1` 连起来可能是已定义的变量 `美元1`。
    private static func emit(_ range: Range<Int>, gaps: [Range<Int>], from source: [UInt16]) -> [UInt16] {
        var output: [UInt16] = []
        var index = range.lowerBound
        for gap in gaps {
            output += source[index..<gap.lowerBound]
            if !gap.isEmpty, isWordEnd(source[gap.lowerBound - 1]) { output += source[gap] }
            index = gap.upperBound
        }
        return output + source[index..<range.upperBound]
    }

    private static func isWordEnd(_ unit: UInt16) -> Bool {
        unit == 0x5F || Unicode.Scalar(unit).map { Character($0).isLetter } ?? false
    }

    private static func isAmountPart(_ category: SyntaxCategory) -> Bool {
        category == .number || category == .currency
    }

    private static func needsSpace(between previous: Piece.Kind, and next: Piece.Kind, hadSpace: Bool) -> Bool {
        switch (previous, next) {
        case (.symbol(.openParen), _), (.symbol(.sign), _), (_, .symbol(.closeParen)), (_, .symbol(.percent)):
            false
        case (.symbol(.binaryOperator), _), (_, .symbol(.binaryOperator)), (_, .symbol(.sign)),
            (.symbol(.equals), _), (_, .symbol(.equals)), (.symbol(.convert), _), (_, .symbol(.convert)):
            true
        default: hadSpace
        }
    }

    private static func isBlank(_ units: ArraySlice<UInt16>) -> Bool {
        units.allSatisfy { Byte.isSpace(utf16: $0) }
    }

    private static func trimmingTrailingSpace(_ line: [UInt16]) -> [UInt16] {
        Array(line[..<(line.lastIndex { !Byte.isSpace(utf16: $0) }.map { $0 + 1 } ?? 0)])
    }
}
