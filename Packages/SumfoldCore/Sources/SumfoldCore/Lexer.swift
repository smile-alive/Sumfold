import Foundation

enum Operator: Sendable, Equatable {
    case add, subtract, multiply, divide, power

    var bindingPower: Int {
        switch self {
        case .add, .subtract: 2
        case .multiply, .divide: 3
        case .power: 4
        }
    }
}

/// 解析器根据位置区分正负号和加减运算符。
enum Token {
    case value(Quantity)
    case op(Operator)
    case percent
    case leftParen
    case rightParen
    /// 包含 `in` 及目标币种。
    case convert(String)
}

/// 相对行首的 UTF-8 字节范围。
struct RawSpan {
    var range: Range<Int>
    var category: SyntaxCategory
}

/// 范围同 `RawSpan`。
struct RawSymbol {
    var range: Range<Int>
    var kind: Symbol
}

enum SumValue {
    case empty
    case value(Quantity)
    case issue(LineIssue)
}

/// 分别记录错误，确保未知词优先于 `sum` 错误，`sum` 错误优先于结构错误。
struct LineFacts {
    var unknown: String?
    var sumIssue: LineIssue?
    var broken = false
    var usesSum = false
    var emptySum = false
}

enum Byte {
    static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D
    }

    /// 原文里的空白。归一化把 U+00A0 和 U+3000 换成空格，所以比 `isSpace(_:)` 多这两个。
    static func isSpace(utf16 unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0D || unit == 0xA0 || unit == 0x3000
    }

    static func isDigit(_ byte: UInt8) -> Bool {
        byte &- 0x30 < 10
    }

    static func isLetter(_ byte: UInt8) -> Bool {
        (byte | 0x20) &- 0x61 < 26
    }

    /// 数量级只检查 ASCII 词边界，因此 `2k元` 有效，`5kg` 中的 k 不算数量级。
    static func isWordByte(_ byte: UInt8) -> Bool {
        isDigit(byte) || isLetter(byte) || byte == 0x5F
    }

    static func lowercased(_ byte: UInt8) -> UInt8 {
        byte &- 0x41 < 26 ? byte | 0x20 : byte
    }

    static func scalarLength(_ lead: UInt8) -> Int {
        lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4
    }
}

/// 按 UTF-8 字节做最长匹配。名称里的空格可匹配连续空白。
private struct CurrencyTrie: Sendable {
    private var label: [UInt8] = [0]
    private var firstChild: [Int32] = [-1]
    private var nextSibling: [Int32] = [-1]
    private var codeIndex: [Int32] = [-1]
    private var rootChildren = [Int32](repeating: -1, count: 256)
    private var codes: [String] = []

    static let shared: CurrencyTrie = {
        assert(Currencies.tableProblems.isEmpty, "货币表写错了：\(Currencies.tableProblems)")
        var trie = CurrencyTrie()
        for code in Currencies.codes {
            trie.insert(code, code)
        }
        for (name, code) in Currencies.systemChineseNames {
            trie.insert(name, code)
        }
        // 手动定义最后写入，优先于系统译名。
        for currency in Currencies.table {
            for spelling in currency.spellings {
                trie.insert(spelling, currency.code)
            }
        }
        return trie
    }()

    private mutating func insert(_ word: String, _ code: String) {
        var node: Int32 = 0
        for byte in word.utf8 {
            node = child(of: node, byte) ?? addChild(to: node, byte)
        }
        codeIndex[Int(node)] = Int32(codes.count)
        codes.append(code)
    }

    private mutating func addChild(to node: Int32, _ byte: UInt8) -> Int32 {
        let new = Int32(label.count)
        label.append(byte)
        firstChild.append(-1)
        codeIndex.append(-1)
        if node == 0 {
            rootChildren[Int(byte)] = new
            nextSibling.append(-1)
        } else {
            nextSibling.append(firstChild[Int(node)])
            firstChild[Int(node)] = new
        }
        return new
    }

    private func child(of node: Int32, _ byte: UInt8) -> Int32? {
        if node == 0 {
            let root = rootChildren[Int(byte)]
            return root < 0 ? nil : root
        }
        var candidate = firstChild[Int(node)]
        while candidate >= 0 {
            if label[Int(candidate)] == byte { return candidate }
            candidate = nextSibling[Int(candidate)]
        }
        return nil
    }

    /// 英文结尾的写法须满足词边界，中文名可以紧接其他汉字。
    func longestMatch(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> (code: String, end: Int)? {
        var node: Int32 = 0
        var index = start
        var best: (code: String, end: Int)?
        while index < bytes.count {
            if Byte.isSpace(bytes[index]) {
                guard let next = child(of: node, 0x20) else { break }
                node = next
                while index < bytes.count, Byte.isSpace(bytes[index]) {
                    index += 1
                }
                continue
            }
            guard let next = child(of: node, bytes[index]) else { break }
            node = next
            index += 1
            let found = codeIndex[Int(node)]
            if found >= 0, !Byte.isWordByte(bytes[index - 1]) || !Lexer.continuesWord(bytes, at: index) {
                best = (codes[Int(found)], index)
            }
        }
        return best
    }
}

struct Variables {
    enum Binding {
        case value(Quantity)
        /// 失败的定义会覆盖旧值。
        case failed
    }

    private var bindings: [String: Binding] = [:]
    /// 同一变量名的等价写法可能占用不同字节数。按规范分解后的标量数估算上限，每个标量最多 4 字节。
    private(set) var longestName = 0

    mutating func set(_ name: String, to value: Quantity?) {
        bindings[name] = value.map(Binding.value) ?? .failed
        longestName = max(longestName, 4 * name.decomposedStringWithCanonicalMapping.unicodeScalars.count)
    }

    func lookup(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Binding? {
        guard range.count <= longestName else { return nil }
        return bindings[String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)]
    }
}

enum Lexer {
    /// 只报告第一个未知词，继续扫描以保留后续高亮。
    static func scan(
        _ bytes: UnsafeBufferPointer<UInt8>, from start: Int, variables: Variables, sum: () -> SumValue,
        tokens: inout [Token], spans: inout [RawSpan], symbols: inout [RawSymbol]
    ) -> LineFacts {
        tokens.removeAll(keepingCapacity: true)
        var facts = LineFacts()
        var index = start

        /// 未知词整体回显，其他字符按字素回显，避免拆开组合字符。
        func unknown(at position: Int) -> Int {
            let run = wordEnd(bytes, from: position)
            if run > position {
                if facts.unknown == nil { facts.unknown = text(bytes, position..<run) }
                return run
            }
            // 后续错误无需回显，按标量跳过即可。
            guard facts.unknown == nil, let character = text(bytes, position..<bytes.count).first else {
                return min(position + Byte.scalarLength(bytes[position]), bytes.count)
            }
            facts.unknown = String(character)
            return position + character.utf8.count
        }

        func amount(at numberStart: Int, prefix: String?) -> Int {
            guard let (value, numberEnd) = number(bytes, at: numberStart) else {
                facts.broken = true
                return malformedNumberEnd(bytes, from: numberStart)
            }
            spans.append(RawSpan(range: numberStart..<numberEnd, category: .number))
            var quantity = Quantity(value: value, unit: prefix.map(Unit.currency))
            guard let suffix = suffixCurrency(bytes, after: numberEnd) else {
                tokens.append(.value(quantity))
                return numberEnd
            }
            spans.append(RawSpan(range: suffix.start..<suffix.end, category: .currency))
            // 前后重复标注同一币种也算错误。
            if prefix != nil { facts.broken = true }
            quantity.unit = .currency(suffix.code)
            tokens.append(.value(quantity))
            return suffix.end
        }

        func word(at wordStart: Int) -> Int {
            let end = wordEnd(bytes, from: wordStart)
            if equalsIgnoringCase(bytes, wordStart..<end, "in") {
                symbols.append(RawSymbol(range: wordStart..<end, kind: .convert))
                return convert(after: end)
            }
            if equalsIgnoringCase(bytes, wordStart..<end, "sum") {
                facts.usesSum = true
                spans.append(RawSpan(range: wordStart..<end, category: .variable))
                switch sum() {
                case .empty:
                    // 用占位值判断 `sum` 是否单独成行。
                    facts.emptySum = true
                    tokens.append(.value(Quantity(value: 0, unit: nil)))
                case .value(let value): tokens.append(.value(value))
                case .issue(let issue): facts.sumIssue = facts.sumIssue ?? issue
                }
                return end
            }
            if let binding = variables.lookup(bytes, wordStart..<end) {
                spans.append(RawSpan(range: wordStart..<end, category: .variable))
                switch binding {
                case .value(let value): tokens.append(.value(value))
                case .failed: facts.broken = true
                }
                return end
            }
            // 只有完整的币种写法才算位置错误，`元旦` 等更长的词照常解析。
            if let match = currency(bytes, at: wordStart), match.prefixable, match.end >= end {
                spans.append(RawSpan(range: wordStart..<match.end, category: .currency))
                facts.broken = true
                return match.end
            }
            return unknown(at: wordStart)
        }

        func convert(after inEnd: Int) -> Int {
            var target = inEnd
            while target < bytes.count, Byte.isSpace(bytes[target]) {
                target += 1
            }
            guard target < bytes.count else {
                facts.broken = true
                return target
            }
            // `in` 右侧要求整词匹配，不能把 `元宝` 拆成币种和余下的字。
            guard let match = currency(bytes, at: target), wordEnd(bytes, from: target) <= match.end else {
                return unknown(at: target)
            }
            spans.append(RawSpan(range: target..<match.end, category: .currency))
            tokens.append(.convert(match.code))
            return match.end
        }

        while index < bytes.count {
            let byte = bytes[index]
            if Byte.isSpace(byte) {
                index += 1
                continue
            }
            if startsNumber(bytes, at: index) {
                index = amount(at: index, prefix: nil)
                continue
            }
            // 若已定义 `美元1`，此处要使用变量值。
            if let match = currency(bytes, at: index), match.prefixable,
                let numberStart = numberAfter(bytes, match.end, symbol: isSymbol(bytes, index, match.end)),
                !isLongerVariable(bytes, index, match.end, variables)
            {
                spans.append(RawSpan(range: index..<match.end, category: .currency))
                index = amount(at: numberStart, prefix: match.code)
                continue
            }
            let token: Token? =
                switch byte {
                case UInt8(ascii: "+"): .op(.add)
                case UInt8(ascii: "-"): .op(.subtract)
                case UInt8(ascii: "*"): .op(.multiply)
                case UInt8(ascii: "/"): .op(.divide)
                case UInt8(ascii: "^"): .op(.power)
                case UInt8(ascii: "%"): .percent
                case UInt8(ascii: "("): .leftParen
                case UInt8(ascii: ")"): .rightParen
                default: nil
                }
            if let token {
                symbols.append(RawSymbol(range: index..<index + 1, kind: symbol(for: token, after: tokens.last)))
                tokens.append(token)
                index += 1
            } else if byte == 0xC3, index + 1 < bytes.count, bytes[index + 1] == 0x97 || bytes[index + 1] == 0xB7 {
                // × 和 ÷。
                symbols.append(RawSymbol(range: index..<index + 2, kind: .binaryOperator))
                tokens.append(.op(bytes[index + 1] == 0x97 ? .multiply : .divide))
                index += 2
            } else if letterLength(bytes, at: index) != nil {
                index = word(at: index)
            } else if let match = currency(bytes, at: index) {
                spans.append(RawSpan(range: index..<match.end, category: .currency))
                facts.broken = true
                index = match.end
            } else {
                index = unknown(at: index)
            }
        }
        return facts
    }

    /// `Parser.prefix` 在行首、运算符和左括号之后读值，那里的加减号是正负号。
    private static func symbol(for token: Token, after previous: Token?) -> Symbol {
        switch token {
        case .op(.add), .op(.subtract):
            switch previous {
            case nil, .op, .leftParen: .sign
            case .value, .percent, .rightParen, .convert: .binaryOperator
            }
        case .op: .binaryOperator
        case .percent: .percent
        case .leftParen: .openParen
        case .rightParen: .closeParen
        case .value, .convert: preconditionFailure("Only punctuation tokens are symbols")
        }
    }

    private static func startsNumber(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        Byte.isDigit(bytes[index])
            || (bytes[index] == UInt8(ascii: ".") && index + 1 < bytes.count && Byte.isDigit(bytes[index + 1]))
    }

    private static func numberAfter(_ bytes: UnsafeBufferPointer<UInt8>, _ index: Int, symbol: Bool) -> Int? {
        var index = index
        if index < bytes.count, Byte.isSpace(bytes[index]) { index += 1 }
        while symbol, index < bytes.count, Byte.isSpace(bytes[index]) {
            index += 1
        }
        return index < bytes.count && startsNumber(bytes, at: index) ? index : nil
    }

    private static func isLongerVariable(
        _ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ currencyEnd: Int, _ variables: Variables
    ) -> Bool {
        // 多读一个字节以排除更长的词。每次都扫到词尾会让连续的币种和数字触发平方复杂度。
        let end = wordEnd(bytes, from: start, limit: start + variables.longestName + 1)
        return end > currencyEnd && variables.lookup(bytes, start..<end) != nil
    }

    private static func suffixCurrency(
        _ bytes: UnsafeBufferPointer<UInt8>, after end: Int
    ) -> (code: String, start: Int, end: Int)? {
        var start = end
        if start < bytes.count, Byte.isSpace(bytes[start]) { start += 1 }
        guard start < bytes.count, let match = currency(bytes, at: start) else { return nil }
        return (match.code, start, match.end)
    }

    private static func isSymbol(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int) -> Bool {
        letterLength(bytes, at: start) == nil || bytes[end - 1] == UInt8(ascii: "$")
    }

    static func text(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    static func isCurrency(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Bool {
        // 将范围末尾视为词边界，避免最长匹配越过变量名。
        let upToEnd = UnsafeBufferPointer(rebasing: bytes[..<range.upperBound])
        return currency(upToEnd, at: range.lowerBound)?.end == range.upperBound
    }

    private static func currency(
        _ bytes: UnsafeBufferPointer<UInt8>, at start: Int
    ) -> (code: String, end: Int, prefixable: Bool)? {
        if let match = CurrencyTrie.shared.longestMatch(bytes, at: start) { return (match.code, match.end, true) }
        guard let match = lowercaseCode(bytes, at: start) else { return nil }
        return (match.code, match.end, false)
    }

    private static func lowercaseCode(
        _ bytes: UnsafeBufferPointer<UInt8>, at start: Int
    ) -> (code: String, end: Int)? {
        var end = start + 3
        guard end <= bytes.count, (start..<end).allSatisfy({ Byte.isLetter(bytes[$0]) }) else { return nil }
        if end < bytes.count, Byte.isLetter(bytes[end]) { end += 1 }
        guard !continuesWord(bytes, at: end) else { return nil }
        let key = String(decoding: (start..<end).map { Byte.lowercased(bytes[$0]) }, as: UTF8.self)
        guard let code = Currencies.lowercaseCodes[key] else { return nil }
        return (code, end)
    }

    /// 直接构造 Decimal，避免二进制浮点误差。超过 38 位有效数字时拒绝计算，防止静默截断。
    private static func number(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> (Decimal, Int)? {
        var index = start
        var significand: UInt64 = 0
        var digitCount = 0
        var fractionDigits = 0
        var inFraction = false
        var hasGroups = false
        // 首尾的零不计入有效位数。
        var significantDigits = 0
        var trailingZeros = 0
        while index < bytes.count {
            let byte = bytes[index]
            if Byte.isDigit(byte) {
                if digitCount < 19 {
                    significand = significand * 10 + UInt64(byte - 0x30)
                }
                digitCount += 1
                fractionDigits += inFraction ? 1 : 0
                if byte != UInt8(ascii: "0") {
                    significantDigits += significantDigits > 0 ? trailingZeros + 1 : 1
                    trailingZeros = 0
                } else if significantDigits > 0 {
                    trailingZeros += 1
                }
            } else if byte == UInt8(ascii: "."), !inFraction, index + 1 < bytes.count,
                Byte.isDigit(bytes[index + 1])
            {
                inFraction = true
            } else if byte == UInt8(ascii: ","), index + 1 < bytes.count, Byte.isDigit(bytes[index + 1]) {
                // 从第二组开始，前一个逗号已限定本组为三位。
                let end = index + 4
                guard !inFraction, hasGroups || (index - start <= 3 && bytes[start] != UInt8(ascii: "0")),
                    end <= bytes.count, bytes[index + 1..<end].allSatisfy(Byte.isDigit),
                    end == bytes.count || !Byte.isDigit(bytes[end])
                else { return nil }
                hasGroups = true
            } else {
                break
            }
            index += 1
        }
        guard significantDigits <= 38 else { return nil }
        var value: Decimal
        if significantDigits > 0, trailingZeros - fractionDigits < -128 {
            // 最末非零位超出 Decimal 的指数范围，此时数值小于 1e-90。
            value = 0
        } else if digitCount <= 19 {
            value = Decimal(sign: .plus, exponent: -fractionDigits, significand: Decimal(significand))
        } else {
            let digits = text(bytes, start..<index).filter { $0 != "," }
            guard let parsed = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            value = parsed
        }
        if let (factor, end) = magnitude(bytes, at: index) {
            value *= factor
            index = end
            guard value.isFinite else { return nil }
        }
        return (value, index)
    }

    /// 跳过整个错误数字，避免把 `1,2` 中的逗号误报为未知字符。
    private static func malformedNumberEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var index = start
        while index < bytes.count,
            Byte.isDigit(bytes[index])
                || ((bytes[index] == UInt8(ascii: ",") || bytes[index] == UInt8(ascii: "."))
                    && index + 1 < bytes.count && Byte.isDigit(bytes[index + 1]))
        {
            index += 1
        }
        return magnitude(bytes, at: index)?.1 ?? index
    }

    private static func magnitude(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> (Decimal, Int)? {
        guard index < bytes.count else { return nil }
        let byte = bytes[index]
        if byte == UInt8(ascii: "k") || byte == UInt8(ascii: "K") || byte == UInt8(ascii: "M") {
            guard index + 1 == bytes.count || !Byte.isWordByte(bytes[index + 1]) else { return nil }
            return (byte == UInt8(ascii: "M") ? 1_000_000 : 1000, index + 1)
        }
        guard index + 2 < bytes.count else { return nil }
        // 万 E4 B8 87，萬 E8 90 AC，亿 E4 BA BF，億 E5 84 84。
        switch (byte, bytes[index + 1], bytes[index + 2]) {
        case (0xE4, 0xB8, 0x87), (0xE8, 0x90, 0xAC): return (10_000, index + 3)
        case (0xE4, 0xBA, 0xBF), (0xE5, 0x84, 0x84): return (100_000_000, index + 3)
        default: return nil
        }
    }

    static func letterLength(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Int? {
        let byte = bytes[index]
        if byte < 0x80 { return Byte.isLetter(byte) || byte == UInt8(ascii: "_") ? 1 : nil }
        guard let (value, length) = scalar(bytes, at: index) else { return nil }
        // 常用汉字都属于字母，跳过逐字查询 Unicode 属性的开销。
        if value >= 0x4E00, value <= 0x9FFF { return length }
        guard let scalar = Unicode.Scalar(value), scalar.properties.isAlphabetic else { return nil }
        return length
    }

    /// 组合符属于前面的字，例如字母后的重音符 U+0301。
    private static func markLength(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Int? {
        guard bytes[index] >= 0x80, let (value, length) = scalar(bytes, at: index),
            let scalar = Unicode.Scalar(value)
        else { return nil }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return length
        default: return nil
        }
    }

    private static func scalar(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> (UInt32, Int)? {
        let length = Byte.scalarLength(bytes[index])
        guard index + length <= bytes.count else { return nil }
        var value = UInt32(bytes[index]) & (length == 2 ? 0x1F : length == 3 ? 0x0F : 0x07)
        for offset in 1..<length {
            value = value << 6 | UInt32(bytes[index + offset] & 0x3F)
        }
        return (value, length)
    }

    private static func continuationLength(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Int? {
        Byte.isDigit(bytes[index]) ? 1 : letterLength(bytes, at: index) ?? markLength(bytes, at: index)
    }

    static func continuesWord(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        index < bytes.count && continuationLength(bytes, at: index) != nil
    }

    /// 词尾按完整的 Unicode 标量对齐，可能超过字节上限 `limit`。
    static func wordEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, limit: Int = .max) -> Int {
        guard start < bytes.count, Byte.isDigit(bytes[start]) || letterLength(bytes, at: start) != nil else {
            return start
        }
        var index = start
        while index < bytes.count, index < limit, let length = continuationLength(bytes, at: index) {
            index += length
        }
        return index
    }

    static func equalsIgnoringCase(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>, _ word: String) -> Bool {
        range.count == word.utf8.count && zip(range, word.utf8).allSatisfy { Byte.lowercased(bytes[$0]) == $1 }
    }
}
