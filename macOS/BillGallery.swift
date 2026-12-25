import SumfoldLibrary
import SwiftUI

struct BillGallery: View {
    @Environment(LibraryModel.self) private var model
    let sections: [BillSection]
    let titles: [URL: String]
    let style: RowStyle

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220, maximum: 220), spacing: 20, alignment: .top)],
                alignment: .leading, spacing: 24
            ) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.bills) { bill in
                            card(bill)
                        }
                    } header: {
                        if let group = section.group {
                            Text(group.title)
                                .font(.title2.bold())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 8)
                        }
                    }
                }
            }
            .padding()
        }
        // 画廊获得焦点后，文件菜单才能操作选中的账单。
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) {
            guard let bill = model.shownSelectedBill else { return .ignored }
            model.openInGallery(bill)
            return .handled
        }
    }

    private func card(_ bill: Bill) -> some View {
        let isSelected = model.selectedBill?.path == bill.url.path
        return VStack(spacing: 4) {
            Text(
                bill.text.split(separator: "\n", maxSplits: 14, omittingEmptySubsequences: false).prefix(14)
                    .joined(separator: "\n")
            )
            .font(.system(size: 9, design: .monospaced))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(12)
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipped()
            .background(.background, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isSelected ? 3 : 1
                    )
            }
            .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
            .padding(.bottom, 4)
            // 缩略图只是排版预览，VoiceOver 读标题和日期就够了，不逐行读账单原文。
            .accessibilityHidden(true)
            Text(titles[bill.url, default: bill.displayTitle])
                .font(.title3)
                .lineLimit(1)
            Group {
                if bill.isDownloaded { Text(style.date(of: bill)) } else { NotDownloadedLabel() }
            }
            .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        // 同时识别两种手势，单击选中无需等待双击判定。
        .onTapGesture(count: 2) { model.openInGallery(bill.url) }
        .simultaneousGesture(TapGesture().onEnded { model.selectedBill = bill.url })
        // VoiceOver 无法直接触发双击手势。
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.openInGallery(bill.url) }
        .contextMenu { BillMenu(bill: bill) }
    }
}
