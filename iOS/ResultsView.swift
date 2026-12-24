import SumfoldLibrary
import UIKit

final class ResultsView: UIView {
    struct Item {
        var text: String
        var isBold: Bool
        var isHint: Bool
        /// 从右边缘向左计算。
        var width: CGFloat
        var baseline: CGFloat
    }

    var items: [Item] = [] {
        didSet { setNeedsDisplay() }
    }
    private var font: UIFont
    private var boldFont: UIFont

    func setFonts(regular: UIFont, bold: UIFont) {
        font = regular
        boldFont = bold
        setNeedsDisplay()
    }

    init(font: UIFont, boldFont: UIFont) {
        self.font = font
        self.boldFont = boldFont
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        // 左栏收起或展开时，正文宽度在系统的动画里变，而重排结果在动画之外。
        // 宽度跟着父视图走，已画好的结果贴着右边，才会和正文一起移动。
        autoresizingMask = .flexibleWidth
        contentMode = .topRight
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        for item in items {
            let string = attributedText(item)
            let width = string.size().width
            let font = item.isBold ? boldFont : font
            let scale = ResultColumn.scale(textWidth: width, columnWidth: item.width)
            context.saveGState()
            context.translateBy(x: bounds.width, y: item.baseline)
            context.scaleBy(x: scale, y: scale)
            string.draw(at: CGPoint(x: -width, y: -font.ascender))
            context.restoreGState()
        }
    }

    /// 只给提示加省略号。金额放不下时整体缩小，截掉任何一位都会变成另一个数。
    private func attributedText(_ item: Item) -> NSAttributedString {
        var string = NSAttributedString(string: item.text, attributes: attributes(item))
        guard item.isHint else { return string }
        var text = item.text
        while string.size().width > item.width, !text.isEmpty {
            text.removeLast()
            string = NSAttributedString(string: text + "…", attributes: attributes(item))
        }
        return string
    }

    private func attributes(_ item: Item) -> [NSAttributedString.Key: Any] {
        [
            .font: item.isBold ? boldFont : font,
            .foregroundColor: item.isHint ? UIColor.secondaryLabel : tintColor ?? .tintColor,
        ]
    }
}
