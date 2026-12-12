import Foundation

/// 编辑区右侧结果列的宽度规则（docs/prd.md 3.4）。
public enum ResultColumn {
    /// 提示能占的宽度。提示右对齐在结果列右边缘，可以向左一直用到这一行正文末尾再留 `gap` 的位置，
    /// 窗口宽、正文短时不必截断；正文长到几乎占满（例如折行的首行）时不少于 `minimum`，即结果列本身的宽度。
    ///
    /// - Parameters:
    ///   - right: 结果列右边缘的 x。
    ///   - lineEnd: 这一行首个 line fragment 正文末尾的 x，和 `right` 同一坐标系。
    ///   - gap: 正文末尾和提示之间至少留的间距。
    ///   - minimum: 结果列宽度，数字结果只用这么宽。
    public static func hintWidth(right: CGFloat, lineEnd: CGFloat, gap: CGFloat, minimum: CGFloat) -> CGFloat {
        max(right - lineEnd - gap, minimum)
    }
}
