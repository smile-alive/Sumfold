import SwiftUI

/// 空列表的占位行也用这套布局，保证和真实账单行一样大。
struct BillRowLayout<Detail: View>: View {
    let title: String
    let amount: String?
    let date: String
    var isSelected = false
    @ViewBuilder let detail: Detail
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 约 6 个汉字，标题和金额并排时至少留这么宽。
    @ScaledMetric(relativeTo: .headline) private var minTitleWidth: CGFloat = 96

    var body: some View {
        // 辅助功能字号下并排放不下，金额会缩得看不清，所以每项各占一行。
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let detailLine =
            isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
        VStack(alignment: .leading, spacing: 3) {
            if isStacked {
                stackedTitle
            } else {
                // ViewThatFits 按理想宽度挑：第一个是都放得下的常规行；第二个调小标题的理想宽度，
                // 长标题照常截断，不会因此换行；金额长到连最小标题宽度都留不出时才上下排。
                ViewThatFits(in: .horizontal) {
                    sideBySideTitle()
                    sideBySideTitle(idealWidth: minTitleWidth)
                    stackedTitle
                }
            }
            detailLine {
                Text(date)
                    .layoutPriority(1)
                detail
                    .foregroundStyle(secondaryStyle)
                    .lineLimit(1)
            }
            .font(.subheadline)
        }
    }

    /// 选中行是蓝底，系统的次要文字只有半透明的白色，金额看不清。
    private var secondaryStyle: HierarchicalShapeStyle {
        isSelected ? .primary : .secondary
    }

    private func sideBySideTitle(idealWidth: CGFloat? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .frame(idealWidth: idealWidth, alignment: .leading)
            Spacer()
            amountText
        }
    }

    private var stackedTitle: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.headline)
                .lineLimit(3)
            amountText
        }
    }

    @ViewBuilder private var amountText: some View {
        if let amount {
            Text(amount)
                .monospacedDigit()
                .foregroundStyle(secondaryStyle)
                .lineLimit(1)
                // 金额少一位就成了另一个数，所以放不下时整体缩小。
                .minimumScaleFactor(0.1)
                .layoutPriority(1)
        }
    }
}
