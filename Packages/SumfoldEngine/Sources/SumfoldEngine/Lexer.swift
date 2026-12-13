import Foundation

enum Operator: Sendable, Equatable {
    case add, subtract, multiply, divide, power

    /// 换算 `in` 的优先级低于加减，见 `Parser.convertPower`，因此 `$10 + $5 in CNY` 换算整个和。
    var bindingPower: Int {
        switch self {
        case .add, .subtract: 2
        case .multiply, .divide: 3
        case .power: 4
        }
    }
}

/// 交给解析器的词法单元。`+`、`-` 是加减还是正负号由解析器按位置判断。
enum Token {
    case value(Quantity)
    case op(Operator)
    case percent
    case leftParen
    case rightParen
    /// `in` 连同右边的币种。
    case convert(String)
}

/// 高亮片段，UTF-8 偏移，相对行首。
struct RawSpan {
    var range: Range<Int>
    var category: SyntaxCategory
}

enum SumValue {
    case empty
    case value(Quantity)
    case issue(LineIssue)
}

/// 一行扫描下来的事实。三种报错分开记，调用方按「不认识、`sum` 的报错、结构错」的顺序取第一个。不认识优先于它左边的结构错。
struct LineFacts {
    var unknown: String?
    var sumIssue: LineIssue?
    /// 东西都认得出，但扫描时已经看出算不出：写错的千分位、放错位置的币种、写了两次的币种、定义失败的变量、`in` 右边为空。
    var broken = false
    var usesSum = false
    var emptySum = false
}

enum Byte {
    static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D
    }

    static func isDigit(_ byte: UInt8) -> Bool {
        byte &- 0x30 < 10
    }

    static func isLetter(_ byte: UInt8) -> Bool {
        (byte | 0x20) &- 0x61 < 26
    }

    /// 英文词的字节。数量级 `k`、`K`、`M` 后面只看它：`5kg` 里没有数量级，`2k元` 仍是 ¥2,000.00。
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

/// `Currencies` 里币种写法的前缀树，按字节最长匹配。词条里的空格匹配任意一段空白，`Chinese   Yuan` 也能认出来。
/// 只构建一次，查找不分配内存。区分大小写，小写的代码另由 `Lexer.lowercaseCode` 按常用清单认，`all`、`top` 不是币种 ALL、TOP。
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
        // 表最后写入，系统升级后哪个中文名和表里的写法撞了，仍按表认。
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

    /// 以英文字节结尾的匹配后面不能接着词字符，包括中文，因此 `USDT`、`USD房租` 里没有 USD。中文名没有这条限制，
    /// 中文没有空格，`100元左右` 仍认出人民币。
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

/// 本文件里已定义的变量。名字是单个词，整词精确匹配，区分大小写。
struct Variables {
    enum Binding {
        case value(Quantity)
        /// 定义这一行算不出。引用它的行也算不出，而不是退回更早的定义。
        case failed
    }

    private var bindings: [String: Binding] = [:]
    /// 能匹配上某个名字的词最多几个字节，比它长的词不用查。字典按 Unicode 规范等价比较，`café` 的合成和分解写法字节数不同；
    /// 等价写法的标量数不超过规范分解后的标量数，每个标量最多 4 字节。
    private(set) var longestName = 0

    mutating func set(_ name: String, to value: Quantity?) {
        bindings[name] = value.map(Binding.value) ?? .failed
        longestName = max(longestName, 4 * name.decomposedStringWithCanonicalMapping.unicodeScalars.count)
    }

    /// - Returns: 没定义时为 nil。
    func lookup(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Binding? {
        guard range.count <= longestName else { return nil }
        return bindings[String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)]
    }
}

/// 一遍扫完一行的 UTF-8 字节，产出词法单元和高亮片段。币种和数量级按位置优先于变量。挨着数字和 `in` 右边是币种，
/// 紧贴数字是数量级，其余位置的词才查变量。
enum Lexer {
    /// 遇到认不出的东西只记下第一处，照常扫完整行，整行的高亮不会在出错处断掉。
    static func scan(
        _ bytes: UnsafeBufferPointer<UInt8>, from start: Int, variables: Variables, sum: SumValue,
        tokens: inout [Token], spans: inout [RawSpan]
    ) -> LineFacts {
        tokens.removeAll(keepingCapacity: true)
        var facts = LineFacts()
        var index = start

        /// 记下认不出的东西并返回它的结尾。词字符开头时取从它开始的一整段词，否则取这一个字素，即用户看到的完整字符，
        /// 不拆开 ZWJ 连起来的 emoji、国旗以及带变体选择符或肤色的 emoji。
        func unknown(at position: Int) -> Int {
            let run = wordEnd(bytes, from: position)
            if run > position {
                if facts.unknown == nil { facts.unknown = text(bytes, position..<run) }
                return run
            }
            // 只有第一处要回显，按字素切分只为它做一次；后面的认不出的东西逐个标量跳过，这一行已经报错了。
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
            // 同一笔金额只能写一次币种，两种相同也不行：`$5 USD`、`$100 CAD`。
            if prefix != nil { facts.broken = true }
            quantity.unit = .currency(suffix.code)
            tokens.append(.value(quantity))
            return suffix.end
        }

        func word(at wordStart: Int) -> Int {
            let end = wordEnd(bytes, from: wordStart)
            if equalsIgnoringCase(bytes, wordStart..<end, "in") {
                return convert(after: end)
            }
            if equalsIgnoringCase(bytes, wordStart..<end, "sum") {
                facts.usesSum = true
                spans.append(RawSpan(range: wordStart..<end, category: .variable))
                switch sum {
                case .empty:
                    // 占位值只用来数这一行是不是只写了 `sum`，不参与计算。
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
            // 认得出但不挨着数字的币种，如 `USD`、`HK$`、`Chinese Yuan`。比币种写法长的词如 `元旦`、`美元汇率` 按普通词处理。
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
            // 币种写法后面还连着词字符时整个是一个词：`in 元宝` 不认识的是 `元宝`。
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
            // 以币种名开头、比它长的整词是已定义的变量时按变量处理：定义了 `美元1` 之后，`美元1` 不能被读成 $1。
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
                tokens.append(token)
                index += 1
            } else if byte == 0xC3, index + 1 < bytes.count, bytes[index + 1] == 0x97 || bytes[index + 1] == 0xB7 {
                // × 和 ÷。
                tokens.append(.op(bytes[index + 1] == 0x97 ? .multiply : .divide))
                index += 2
            } else if letterLength(bytes, at: index) != nil {
                index = word(at: index)
            } else if let match = currency(bytes, at: index) {
                // 不挨着数字的币种符号：`$`、`$-5` 里的 `$`。
                spans.append(RawSpan(range: index..<match.end, category: .currency))
                facts.broken = true
                index = match.end
            } else {
                index = unknown(at: index)
            }
        }
        return facts
    }

    private static func startsNumber(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        Byte.isDigit(bytes[index])
            || (bytes[index] == UInt8(ascii: ".") && index + 1 < bytes.count && Byte.isDigit(bytes[index + 1]))
    }

    /// 返回前置币种后面的数字起点，允许紧贴或隔一个空白。货币符号如 `$`、`HK$` 不会是词的一部分，隔多个空白也归后面的数字，例如 `$  5`。
    private static func numberAfter(_ bytes: UnsafeBufferPointer<UInt8>, _ index: Int, symbol: Bool) -> Int? {
        var index = index
        if index < bytes.count, Byte.isSpace(bytes[index]) { index += 1 }
        while symbol, index < bytes.count, Byte.isSpace(bytes[index]) {
            index += 1
        }
        return index < bytes.count && startsNumber(bytes, at: index) ? index : nil
    }

    /// 判断从 `start` 起的整词是否比币种写法长且为已定义的变量，包括定义失败的变量。和币种写法完全相同的名字是保留字，不会是变量。
    private static func isLongerVariable(
        _ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ currencyEnd: Int, _ variables: Variables
    ) -> Bool {
        // 只扫到最长变量名再多一个字节：词更长就不可能是变量，不必扫完整个词。否则一长串连写的币种和数字会变成平方复杂度。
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
        // 截到 `range` 结尾，最长匹配不会越过它，结尾也满足英文写法的词边界。
        let upToEnd = UnsafeBufferPointer(rebasing: bytes[..<range.upperBound])
        return currency(upToEnd, at: range.lowerBound)?.end == range.upperBound
    }

    /// `start` 处的币种写法。`prefixable` 为 false 的是小写或混合大小写的代码，只能写在数字后面或 `in` 右边。
    private static func currency(
        _ bytes: UnsafeBufferPointer<UInt8>, at start: Int
    ) -> (code: String, end: Int, prefixable: Bool)? {
        if let match = CurrencyTrie.shared.longestMatch(bytes, at: start) { return (match.code, match.end, true) }
        guard let code = lowercaseCode(bytes, at: start) else { return nil }
        return (code, start + 3, false)
    }

    private static func lowercaseCode(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> String? {
        let end = start + 3
        guard end <= bytes.count, (start..<end).allSatisfy({ Byte.isLetter(bytes[$0]) }), !continuesWord(bytes, at: end)
        else { return nil }
        let key = String(decoding: (start..<end).map { Byte.lowercased(bytes[$0]) }, as: UTF8.self)
        return Currencies.lowercaseCodes[key]
    }

    /// 解析数字和可选的小数部分，直接拼成 `Decimal` 以保持 `1.005` 精确，再乘上紧贴的数量级。数字之间的逗号是千分位，
    /// 如 `1,234`、`12,345,678.90`，开头一到三位，之后每组正好三位。其他位置上后面跟数字的逗号如 `1,2`、`1.5,000`
    /// 会让整个数判为格式错误，避免丢掉后半段而显示错的金额。后面不是数字的逗号不属于这个数。格式错误、溢出或有效数字超过
    /// `Decimal` 的 38 位时返回 nil，避免多出的位数被截掉。小到 `Decimal` 的指数表示不了的数按 0 处理，在任何精度下都显示 0。
    private static func number(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> (Decimal, Int)? {
        var index = start
        var significand: UInt64 = 0
        var digitCount = 0
        var fractionDigits = 0
        var inFraction = false
        var hasGroups = false
        // 从第一个非零数字到最后一个非零数字的位数，和最后一个非零数字后面的零。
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
                // 后面的逗号不用再查本组长度，下面的检查已经把它定成三位。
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
            // 最后一个非零数字低于 Decimal 的最小指数，整个数小于 1e-90。
            value = 0
        } else if digitCount <= 19 {
            value = Decimal(sign: .plus, exponent: -fractionDigits, significand: Decimal(significand))
        } else {
            // 超过 UInt64 位数的数字很少见，走慢的解析即可。
            let digits = text(bytes, start..<index).filter { $0 != "," }
            guard let parsed = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            value = parsed
        }
        if let (factor, end) = magnitude(bytes, at: index) {
            value *= factor
            index = end
            // Decimal 溢出时不报错，直接变成 NaN。
            guard value.isFinite else { return nil }
        }
        return (value, index)
    }

    /// 返回格式错误数字的结尾，包含数字、后面跟数字的 `,` 和 `.` 以及紧贴的数量级。整段跳过后，`1,2` 只报「无法计算」，不会剩下 `,2`。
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

    /// 紧贴数字的数量级。隔了空格的 `3.5 万` 不是数量级，`k`、`K`、`M` 后面紧跟英文字母、数字或 `_` 时也不是，如 `5kg`、`2k5`。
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

    /// 能组成词的字母，包括英文字母、`_`，以及中文等 Unicode Alphabetic 字符。中文标点、emoji、货币符号和
    /// `×`、`÷` 不是字母，各自按一个字素回显。返回字节长度。
    static func letterLength(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Int? {
        let byte = bytes[index]
        if byte < 0x80 { return Byte.isLetter(byte) || byte == UInt8(ascii: "_") ? 1 : nil }
        guard let (value, length) = scalar(bytes, at: index) else { return nil }
        // 常用汉字 U+4E00 到 U+9FFF 都是字母，跳过属性查询。长段中文说明是最常见的不认识的行。
        if value >= 0x4E00, value <= 0x9FFF { return length }
        guard let scalar = Unicode.Scalar(value), scalar.properties.isAlphabetic else { return nil }
        return length
    }

    /// Unicode Mark 类的组合符，包括重音符 U+0301、假名的浊点 U+3099 和天城文的 virama U+094D。它们属于前面的字，
    /// 接在词字符后面时是词的一部分，例如 `cafe` 加 U+0301 是一个词，和 `café` 是同一个名字。返回字节长度。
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

    /// 返回从 `start` 起一个词的结尾。词以字母、中文、数字 0 到 9 或 `_` 开头，后面接着这些字符和组合符。`start` 不能开始
    /// 一个词时返回 `start`。
    /// - Parameter limit: 扫到这里就停，返回值可能超过它一个字符以内。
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
