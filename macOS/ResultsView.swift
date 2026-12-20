import AppKit
import SumfoldLibrary

final class ResultsView: NSView {
    struct Item {
        var text: String
        var isBold: Bool
        var isHint: Bool
        /// 从右边缘向左计算。
        var width: CGFloat
        var baseline: CGFloat
    }

    private static let resultLabel = String(localized: "Result")
    private static let hintLabel = String(localized: "Hint")

    /// 先设置 frame，悬停提示和无障碍元素都依赖右边缘的位置。
    var items: [Item] = [] {
        didSet {
            needsDisplay = true
            truncatedHints = items.filter { $0.isHint && plainText($0).size().width > $0.width }
                .map { (frame(of: $0), $0.text) }
            updateResultElements()
        }
    }
    var font: NSFont
    var boldFont: NSFont
    private(set) var truncatedHints: [(rect: NSRect, text: String)] = []
    /// 复用无障碍元素，避免重新布局时 VoiceOver 丢失焦点。
    private(set) var resultElements: [ResultElement] = []

    init(font: NSFont, boldFont: NSFont) {
        self.font = font
        self.boldFont = boldFont
        super.init(frame: .zero)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for item in items {
            let string = attributedText(item)
            let width = string.size().width
            let scale = ResultColumn.scale(textWidth: width, columnWidth: item.width)
            context.saveGState()
            context.translateBy(x: bounds.width, y: item.baseline)
            context.scaleBy(x: scale, y: scale)
            // 未指定 .usesLineFragmentOrigin 时，矩形原点在文字基线上。
            string.draw(with: NSRect(x: -width, y: 0, width: width, height: 0), options: [])
            context.restoreGState()
        }
    }

    /// 只给提示加省略号。金额放不下时整体缩小，截掉任何一位都会变成另一个数。
    private func attributedText(_ item: Item) -> NSAttributedString {
        var string = plainText(item)
        guard item.isHint else { return string }
        var text = item.text
        while string.size().width > item.width, !text.isEmpty {
            text.removeLast()
            string = NSAttributedString(string: text + "…", attributes: attributes(item))
        }
        return string
    }

    private func plainText(_ item: Item) -> NSAttributedString {
        NSAttributedString(string: item.text, attributes: attributes(item))
    }

    private func attributes(_ item: Item) -> [NSAttributedString.Key: Any] {
        [
            .font: item.isBold ? boldFont : font,
            .foregroundColor: item.isHint ? NSColor.secondaryLabelColor : NSColor.controlAccentColor,
        ]
    }

    private func frame(of item: Item) -> NSRect {
        let font = item.isBold ? boldFont : font
        let width = attributedText(item).size().width
        let scale = ResultColumn.scale(textWidth: width, columnWidth: item.width)
        return NSRect(
            x: bounds.width - width * scale, y: item.baseline - font.ascender * scale, width: width * scale,
            height: (font.ascender - font.descender) * scale)
    }

    // NSTextView 不会自动把子视图列入无障碍树，需通过 accessibilityChildren 提供结果。
    override func isAccessibilityElement() -> Bool { false }

    private func updateResultElements() {
        guard let textView = superview else { return }
        while resultElements.count < items.count {
            let element = ResultElement(view: self)
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityParent(textView)
            resultElements.append(element)
        }
        resultElements.removeLast(resultElements.count - items.count)
        for (element, item) in zip(resultElements, items) {
            element.setAccessibilityLabel(item.isHint ? Self.hintLabel : Self.resultLabel)
            element.setAccessibilityValue(item.text)
            element.rect = frame(of: item)
        }
    }
}

/// 查询时再换算屏幕坐标，避免滚动后位置过期。由 AppKit 处理翻转视图的纵轴。
/// 无障碍回调没有 actor 隔离，但 AppKit 在主线程调用它。
nonisolated final class ResultElement: NSAccessibilityElement {
    private weak var view: NSView?
    var rect = NSRect.zero

    init(view: NSView) {
        self.view = view
        super.init()
    }

    override func accessibilityFrame() -> NSRect {
        let (view, rect) = (view, rect)
        return MainActor.assumeIsolated {
            guard let view, let window = view.window else { return .zero }
            return window.convertToScreen(view.convert(rect, to: nil))
        }
    }
}

extension ResultsView: NSViewToolTipOwner {
    func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        let point = convert(point, from: view)
        return truncatedHints.first { $0.rect.contains(point) }?.text ?? ""
    }
}
