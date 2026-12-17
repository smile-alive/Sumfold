import SumfoldLibrary
import SwiftUI

struct BillGallery: View {
    @Environment(LibraryModel.self) private var model
    let sections: [BillSection]
    let titles: [URL: String]
    let style: RowStyle
    let delete: (Bill) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(
                // 列数随可用宽度变化，iPhone 竖屏是两列。
                columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)],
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
    }

    private func card(_ bill: Bill) -> some View {
        Button {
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
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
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
        .contextMenu { BillMenu(bill: bill) { delete(bill) } }
    }
}
