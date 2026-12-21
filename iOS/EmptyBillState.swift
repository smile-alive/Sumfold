import SumfoldLibrary
import SwiftUI

/// 列表和画廊共用的空状态，贴顶放在账单会出现的位置。两种插图叠在同一块区域里，
/// 区域按较高的占位行定高，切换视图时下面的提示不会移动。
struct EmptyBillState: View {
    let folderName: String?
    let viewMode: BillViewMode
    let showsFolder: Bool

    var body: some View {
        // 横屏放不下插图和提示时可以滚动。
        ScrollView {
            // 卡片贴着插图区底部，和提示的间距与画廊原来的空状态一样。
            VStack(spacing: 28) {
                ZStack(alignment: .bottom) {
                    EmptyBillRows(showsFolder: showsFolder)
                        .opacity(viewMode == .list ? 1 : 0)
                    EmptyCardStack()
                        .opacity(viewMode == .gallery ? 1 : 0)
                }
                EmptyBillMessage(folderName: folderName)
            }
            .padding()
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// 淡化的占位行提示账单会出现在哪里，样式和 Mac 端一致，内容按真实账单行排。
private struct EmptyBillRows: View {
    let showsFolder: Bool

    /// 占位样式对中文只量出部分字宽，示例文字用拉丁字符。
    private static let samples = [
        (title: "Monthly bills", amount: "5,123.45 CNY", folder: "Home", preview: "Rent = ¥4800"),
        (title: "Coffee", amount: "39.80 USD", folder: "Daily", preview: "Latte $5.20 × 2"),
        (title: "Year-end trip", amount: "12,400.00 CNY", folder: "Travel", preview: "Flights ¥2380"),
    ]

    var body: some View {
        let date = Date.now.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened).locale(AppLanguage.shared.locale))
        VStack(spacing: 12) {
            ForEach(Self.samples.indices, id: \.self) { index in
                let sample = Self.samples[index]
                BillRowLayout(title: sample.title, amount: sample.amount, date: date) {
                    BillRowDetail(showsFolder: showsFolder, folder: sample.folder, preview: sample.preview)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background {
                    if index == 0 {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .opacity([1, 0.6, 0.3][index])
            }
        }
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
