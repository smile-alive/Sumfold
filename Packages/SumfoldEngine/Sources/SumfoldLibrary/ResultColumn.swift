import Foundation

public enum ResultColumn {
    /// 正文连同结果列的最大宽度，再宽结果就离算式太远。
    public static let maxContentWidth: CGFloat = 760

    /// 超出最大宽度的部分平分到两侧。
    public static func sideMargin(availableWidth: CGFloat) -> CGFloat {
        max(availableWidth - maxContentWidth, 0) / 2
    }

    /// `lineEnd` 是首个折行片段的文字末端，与 `right` 使用同一坐标系。
    /// 提示可以向左占用正文后的空白，至少保留结果列的宽度。
    public static func hintWidth(right: CGFloat, lineEnd: CGFloat, gap: CGFloat, minimum: CGFloat) -> CGFloat {
        max(right - lineEnd - gap, minimum)
    }

    /// 文字放不下时缩到列宽以内，放得下时保持原大小。
    public static func scale(textWidth: CGFloat, columnWidth: CGFloat) -> CGFloat {
        textWidth > columnWidth ? columnWidth / textWidth : 1
    }
}
