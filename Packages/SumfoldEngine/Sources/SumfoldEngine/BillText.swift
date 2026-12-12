/// 账单文件保存的文本：只有表达式，一行一个，LF 换行。
public enum BillText {
    /// 把其他换行都换成 LF：编辑器、旧 Mac 文件和同步工具留下的 CRLF 和单独的 CR，以及从网页或 Pages 粘贴来的 U+0085、
    /// U+2028 和 U+2029。编辑器在它们每一个处换行，`Calculator.evaluate` 只在 LF 处换行，留着它们会让结果显示在错的行上。
    ///
    /// 按 UTF-8 字节处理，因为每打开一个文件都要跑一遍，按标量循环的耗时和打开的其余步骤差不多。
    public static func normalizingLineBreaks(_ text: String) -> String {
        var text = text
        return text.withUTF8 { bytes in
            var output: [UInt8] = []
            output.reserveCapacity(bytes.count)
            var index = 0
            while index < bytes.count {
                let rest = bytes[index...]
                let breakLength =
                    switch bytes[index] {
                    case 0x0D: rest.starts(with: crlf) ? 2 : 1
                    case 0xC2: rest.starts(with: nextLine) ? 2 : 0
                    case 0xE2: rest.starts(with: lineSeparator) || rest.starts(with: paragraphSeparator) ? 3 : 0
                    default: 0
                    }
                output.append(breakLength > 0 ? 0x0A : bytes[index])
                index += max(breakLength, 1)
            }
            return String(decoding: output, as: UTF8.self)
        }
    }

    private static let crlf = Array("\r\n".utf8)
    private static let nextLine = Array("\u{85}".utf8)
    private static let lineSeparator = Array("\u{2028}".utf8)
    private static let paragraphSeparator = Array("\u{2029}".utf8)

    /// 文件、粘贴或输入的文本在编辑器里的文本：换行统一成 LF，NBSP 换成普通空格，去掉 U+FEFF。编辑器、保存的文件和计算看到的
    /// 文本因此一致，重新打开也不会变。U+FEFF 是从别处复制来的 BOM，看不见，留着会让 `# 标题` 不再是标题行，算式报
    /// 引号里什么都看不见的 不认识。
    public static func editorText(_ text: String) -> String {
        normalizingLineBreaks(text).replacing("\u{00A0}", with: " ").replacing("\u{FEFF}", with: "")
    }

    /// 账单的标题：第一行去掉开头的 `#`、行尾注释和首尾空白。标题行的判断直接取 `Calculator` 的标题高亮片段，两边因此一致：
    /// `# ` 前可以有空白，`#` 后可以是半角空格、NBSP 或全角空格，单独的 `#` 是空标题，`#标题` 不是标题行，原样作为标题。
    /// 编辑器、账单列表、按名称排序和跟着标题改的文件名都用它。
    public static func title(of text: String) -> String {
        let firstLine = String(normalizingLineBreaks(text).prefix { $0 != "\n" })
        guard let header = Calculator.evaluate(firstLine).lines[0].spans.first(where: { $0.category == .header }) else {
            return firstLine
        }
        let units = firstLine.utf16
        let start = units.index(units.startIndex, offsetBy: header.range.lowerBound)
        let end = units.index(units.startIndex, offsetBy: header.range.upperBound)
        // 片段从 `#` 开始，到注释前结束。按标量去掉 `#` 和首尾空白：按字符去会把 `# ` 的空格连同后面的组合符当成一个字符
        // 丢掉。
        let scalars = Substring(units[start..<end]).unicodeScalars.dropFirst()
        let isText = { (scalar: Unicode.Scalar) in !scalar.properties.isWhitespace }
        guard let first = scalars.firstIndex(where: isText), let last = scalars.lastIndex(where: isText) else {
            return ""
        }
        return String(Substring(scalars[first...last]))
    }
}
