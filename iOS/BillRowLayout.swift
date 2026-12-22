import SwiftUI

/// 空列表的占位行也用这套布局，保证和真实账单行一样大。
struct BillRowLayout<Detail: View>: View {
    let title: String
    let amount: String?
    let date: String
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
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
        .padding(.vertical, 2)
    }
}
