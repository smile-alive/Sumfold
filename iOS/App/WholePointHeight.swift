import SwiftUI

extension View {
    /// 高度由文字决定的内容放进 safeAreaInset 或 safeAreaBar 前先取整。
    /// 高度带小数时，系统反复计算的位置会差出 1e-14，每次都当成有变化而重新布局，app 卡死。
    func wholePointHeight() -> some View {
        WholePointHeight { self }
    }
}

private struct WholePointHeight: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(proposal)
        return CGSize(width: size.width, height: size.height.rounded(.up))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
