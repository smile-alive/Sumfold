import SwiftUI

/// 空列表的占位行也用这套布局，保证和真实账单行一样大。
struct BillRowLayout<Detail: View>: View {
    let title: String
    let amount: String?
    let date: String
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if let amount {
                    Text(amount)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.8)
                        .help(amount)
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
        .padding(.vertical, 7)
        .padding(.leading, 14)
        .padding(.trailing, 4)
    }
}
