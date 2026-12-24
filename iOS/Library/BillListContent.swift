import SumfoldLibrary
import SwiftUI

/// 文件夹页搜索时也用它显示结果。
struct BillListContent: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.isSplit) private var isSplit
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AppStorage(BillViewMode.storageKey) private var viewMode = BillViewMode.list

    var body: some View {
        let listing = model.billListing
        let sections = listing.sections
        let bills = sections.flatMap(\.bills)
        let titles = listing.titles
        let style = RowStyle(
            sort: model.listSettings.sort, showsFolder: model.isSearching || model.selectedFolder == nil)
        let delete = { (bill: Bill) -> Void in
            model.trashBill(bill.url, title: titles[bill.url, default: bill.displayTitle])
        }
        Group {
            switch viewMode {
            case .list: list(sections, titles: titles, style: style, delete: delete)
            case .gallery: BillGallery(sections: sections, titles: titles, style: style, delete: delete)
            }
        }
        // 空状态盖满整页，放在撤销栏下面一层，撤销按钮才点得到。
        .overlay {
            if bills.isEmpty, model.tree != nil {
                if model.isSearching {
                    ContentUnavailableView.search(text: model.searchText)
                        // 横屏弹出键盘后，剩下的高度放不下这段文字和撤销条。
                        .opacity(verticalSizeClass == .compact && model.pendingTrash != nil ? 0 : 1)
                } else {
                    EmptyBillState(
                        folderName: model.selectedFolderName, viewMode: viewMode, showsFolder: style.showsFolder)
                }
            }
        }
        .undoTrashBar()
        .safeAreaInset(edge: .top) {
            // 扫描失败时列表仍显示上一次的快照。
            if let error = model.scanError {
                Label("This list may be out of date: \(error)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .wholePointHeight()
                    .background(.bar)
            }
        }
    }

    private func list(
        _ sections: [BillSection], titles: [URL: String], style: RowStyle, delete: @escaping (Bill) -> Void
    ) -> some View {
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.bills) { bill in
                        Button {
                            model.selectedBill = bill.url
                        } label: {
                            BillRow(
                                bill: bill, title: titles[bill.url, default: bill.displayTitle], style: style,
                                folder: model.displayPath(of: bill.url.deletingLastPathComponent()))
                        }
                        .foregroundStyle(.primary)
                        .listRowBackground(Color(isOpen(bill) ? .systemGray4 : .secondarySystemGroupedBackground))
                        // 打开的账单只靠底色区分，VoiceOver 要读出「已选中」。
                        .accessibilityAddTraits(isOpen(bill) ? .isSelected : [])
                        .contextMenu { BillMenu(bill: bill) { delete(bill) } }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(bill) }
                        }
                    }
                } header: {
                    if let group = section.group {
                        BillSectionHeader(title: group.title)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        // 没有行的分组列表背景是白色，所以自己铺底色，和画廊一致。
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
    }

    private func isOpen(_ bill: Bill) -> Bool {
        isSplit && model.selectedBill?.path == bill.url.path
    }
}

struct BillSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.bold())
            // iPad 的分组标题把 .primary 画成灰色。
            .foregroundStyle(Color.primary)
            .textCase(nil)
    }
}
