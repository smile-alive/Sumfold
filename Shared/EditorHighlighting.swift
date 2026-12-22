import SumfoldEngine
import SumfoldLibrary

#if os(macOS)
    import AppKit

    typealias PlatformColor = NSColor
    typealias PlatformFont = NSFont

    extension NSColor {
        fileprivate static var link: NSColor { .linkColor }
        fileprivate static var label: NSColor { .labelColor }
        fileprivate static var secondaryLabel: NSColor { .secondaryLabelColor }
    }
#else
    import UIKit

    typealias PlatformColor = UIColor
    typealias PlatformFont = UIFont
#endif

/// 变量和币种在深浅背景下的对比度须达到 4.5:1，注释须达到 3:1。
private enum SyntaxColor {
    static func color(for category: SyntaxCategory) -> PlatformColor {
        switch category {
        case .variable: .link
        case .number: .label
        case .currency: .systemIndigo
        case .comment: .secondaryLabel
        case .header: .label
        }
    }
}

extension NSTextLayoutManager {
    /// 渲染属性不触发布局，重新上色时滚动位置保持不变。
    /// `markedLocation` 是输入法组字的起点，所在段落不重新上色。
    func colorSyntax(
        in fragment: NSTextLayoutFragment, contentStorage: NSTextContentStorage, lineResults: LineResults,
        markedLocation: Int? = nil
    ) {
        let paragraph = fragment.rangeInElement
        let start = contentStorage.offset(from: contentStorage.documentRange.location, to: paragraph.location)
        let length = contentStorage.offset(from: paragraph.location, to: paragraph.endLocation)
        if let markedLocation, (start...start + length).contains(markedLocation) { return }
        setRenderingAttributes([:], for: paragraph)
        let line = lineResults.lineIndex(at: start)
        let lines = lineResults.lines
        guard line < lines.count, line < lineResults.evaluatedLineStarts.count else { return }
        let evaluatedStart = lineResults.evaluatedLineStarts[line]
        for span in lines[line].spans where span.range.upperBound - evaluatedStart <= length {
            guard
                let lower = contentStorage.location(
                    paragraph.location, offsetBy: span.range.lowerBound - evaluatedStart),
                let upper = contentStorage.location(lower, offsetBy: span.range.count),
                let range = NSTextRange(location: lower, end: upper)
            else { continue }
            setRenderingAttributes([.foregroundColor: SyntaxColor.color(for: span.category)], for: range)
        }
    }
}

extension NSTextStorage {
    /// 字重影响布局，必须写入文本存储。只识别 `bold` 这一种粗体，换字号后要先重设整段字体。
    func boldHeaders(of lineResults: LineResults, regular: PlatformFont, bold: PlatformFont) {
        var headers = IndexSet()
        // addAttribute 遇到越界范围会抛出 NSRangeException。
        let length = self.length
        for line in lineResults.lines {
            for span in line.spans where span.category == .header {
                headers.insert(integersIn: span.range.clamped(to: 0..<length))
            }
        }
        var current = IndexSet()
        enumerateAttribute(.font, in: NSRange(location: 0, length: length)) { value, range, _ in
            if (value as? PlatformFont) == bold {
                current.insert(integersIn: range.location..<NSMaxRange(range))
            }
        }
        let toBold = headers.subtracting(current)
        let toRegular = current.subtracting(headers)
        guard !toBold.isEmpty || !toRegular.isEmpty else { return }
        beginEditing()
        for range in toBold.rangeView {
            addAttribute(.font, value: bold, range: NSRange(range))
        }
        for range in toRegular.rangeView {
            addAttribute(.font, value: regular, range: NSRange(range))
        }
        endEditing()
    }
}
