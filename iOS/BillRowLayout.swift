import SwiftUI

/// 空列表的占位行也用这套布局，保证和真实账单行一样大。
struct BillRowLayout<Detail: View>: View {
    let title: String
    let amount: String?
    let date: String
    @ViewBuilder let detail: Detail
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // 辅助功能字号下并排放不下，金额会被截成另一个数，所以每项各占一行。
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let titleLine =
            isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        let detailLine =
            isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
        VStack(alignment: .leading, spacing: 3) {
            titleLine {
                Text(title)
                    .font(.headline)
                    .lineLimit(isStacked ? 3 : 1)
                if !isStacked { Spacer() }
                if let amount {
                    Text(amount)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(isStacked ? 0.35 : 0.8)
                }
            }
            detailLine {
                Text(date)
                    .layoutPriority(1)
                detail
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}
