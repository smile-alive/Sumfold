public enum BillText {
    /// 计算器只按 LF 分行。先统一换行符，避免结果与编辑器行号错位。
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

    /// 统一换行和空格，移除会干扰标题及算式识别的 U+FEFF。
    public static func editorText(_ text: String) -> String {
        normalizingLineBreaks(text).replacing("\u{00A0}", with: " ").replacing("\u{FEFF}", with: "")
    }

    /// 按引擎的标题范围提取首行文字，忽略标题标记和行尾注释。非标题行原样返回。
    public static func title(of text: String) -> String {
        let firstLine = String(normalizingLineBreaks(text).prefix { $0 != "\n" })
        guard let header = Calculator.evaluate(firstLine).lines[0].spans.first(where: { $0.category == .header }) else {
            return firstLine
        }
        let units = firstLine.utf16
        let start = units.index(units.startIndex, offsetBy: header.range.lowerBound)
        let end = units.index(units.startIndex, offsetBy: header.range.upperBound)
        // 按标量裁剪，保留紧跟在空格后的组合符。
        let scalars = Substring(units[start..<end]).unicodeScalars.dropFirst()
        let isText = { (scalar: Unicode.Scalar) in !scalar.properties.isWhitespace }
        guard let first = scalars.firstIndex(where: isText), let last = scalars.lastIndex(where: isText) else {
            return ""
        }
        return String(Substring(scalars[first...last]))
    }
}
