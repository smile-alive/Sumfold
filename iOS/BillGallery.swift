import SumfoldLibrary
import SwiftUI

struct BillGallery: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.showsBillSelection) private var showsSelection
    @State private var columnCount = 2
    let sections: [BillSection]
    let titles: [URL: String]
    let style: RowStyle
    let delete: (Bill) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: columnCount),
                alignment: .leading, spacing: 20
            ) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.bills) { bill in
                            card(bill)
                        }
                    } header: {
                        if let group = section.group {
                            Text(group.title)
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 8)
                        }
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .onGeometryChange(for: Int.self, of: Self.columnCount) { columnCount = $0 }
    }

    /// 每列至少 150pt，iPhone 竖屏是两列。折痕横穿画廊时只排双数列，卡片不会被折在中间。
    nonisolated private static func columnCount(in proxy: GeometryProxy) -> Int {
        let count = max(1, Int((proxy.size.width - 32 + 16) / (150 + 16)))
        // 只有竖着的折痕会切开一行卡片；横屏时折痕是横的，不用取偶数。
        let isDivided = proxy.reservedRegions(kind: .division).contains {
            $0.isActive && $0.frame.height > $0.frame.width
        }
        return isDivided && count > 1 ? count - count % 2 : count
    }

    private func card(_ bill: Bill) -> some View {
        let isOpen = showsSelection && model.selectedBill?.path == bill.url.path
        return Button {
            model.selectedBill = bill.url
        } label: {
            VStack(spacing: 4) {
                Color(.secondarySystemGroupedBackground)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        Text(
                            bill.text.split(separator: "\n", omittingEmptySubsequences: false).prefix(12)
                                .joined(separator: "\n")
                        )
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(.primary)
                        .padding(10)
                    }
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay {
                        if isOpen {
                            RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 3)
                        } else {
                            RoundedRectangle(cornerRadius: 12).strokeBorder(.separator)
                        }
                    }
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                Text(titles[bill.url, default: bill.displayTitle])
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(style.date(of: bill))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .contextMenu { BillMenu(bill: bill) { delete(bill) } }
    }
}
