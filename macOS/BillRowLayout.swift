import SwiftUI

/// 空列表的占位行也用这套布局，保证和真实账单行一样大。
struct BillRowLayout<Detail: View>: View {
    let title: String
    let amount: String?
    let date: String
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // ViewThatFits 按理想宽度挑：第一个是都放得下的常规行；第二个调小标题的理想宽度，
            // 长标题照常截断，不会因此换行；金额长到连最小标题宽度都留不出时才上下排。
            ViewThatFits(in: .horizontal) {
                sideBySideTitle()
                sideBySideTitle(idealWidth: 80)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(3)
                    amountText
                }
            }
            HStack(spacing: 6) {
                Text(date)
                    .layoutPriority(1)
                detail
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.subheadline)
        }
        // 默认分隔线会跟着文件夹标签的文字缩进。
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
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

    @ViewBuilder private var amountText: some View {
        if let amount {
            Text(amount)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                // 金额少一位就成了另一个数，所以放不下时整体缩小。
                .minimumScaleFactor(0.1)
                .layoutPriority(1)
                .help(amount)
        }
    }
}
