/// 整理前后两段文本的差异，用一次替换表示，偏移按 UTF-16 计算。
public struct TextReplacement: Equatable, Sendable {
    /// 原文中被替换的范围。
    public let range: Range<Int>
    public let replacement: [UInt16]
    private let original: [UInt16]

    /// 两段文本相同时返回 nil。
    public init?(from old: [UInt16], to new: [UInt16]) {
        guard old != new else { return nil }
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let suffix = zip(old[prefix...].reversed(), new[prefix...].reversed()).prefix { $0 == $1 }.count
        range = prefix..<old.count - suffix
        replacement = Array(new[prefix..<new.count - suffix])
        original = Array(old[range])
    }

    /// 把原文中的位置换算到替换后的文本。替换范围外的位置只平移长度差。
    /// 范围内的位置按非空白字符对齐。原位置后面紧跟一个字符时，换算到该字符前。
    /// 原位置后面是空白时，仍换算到两侧字符之间。
    public func map(_ offset: Int) -> Int {
        if offset <= range.lowerBound { return offset }
        if offset >= range.upperBound { return offset + replacement.count - original.count }
        let local = offset - range.lowerBound
        let target = original[..<local].count { !Byte.isSpace(utf16: $0) }
        let beforeCharacter = !Byte.isSpace(utf16: original[local])
        var seen = 0
        for (index, unit) in replacement.enumerated() {
            let isCharacter = !Byte.isSpace(utf16: unit)
            if seen == target, isCharacter || !beforeCharacter { return range.lowerBound + index }
            if isCharacter { seen += 1 }
        }
        return range.lowerBound + replacement.count
    }
}
