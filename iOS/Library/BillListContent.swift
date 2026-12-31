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
        .safeAreaBar(edge: .top) {
            // 扫描失败时列表仍显示上一次的快照。
            if let error = model.scanError {
                Label("This list may be out of date: \(error)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .wholePointHeight()
            }
        }
    }

    private func list(
        _ sections: [BillSection], titles: [URL: String], style: RowStyle, delete: @escaping (Bill) -> Void
    ) -> some View {
        List(selection: openBill) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.bills) { bill in
                        let isSelected = openBill.wrappedValue == bill.url
                        // 不包 Button：Button 会自己定文字颜色，选中行变蓝底时文字不会跟着变白。
                        BillRow(
                            bill: bill, title: titles[bill.url, default: bill.displayTitle], style: style,
                            folder: model.displayPath(of: bill.url.deletingLastPathComponent()),
                            isSelected: isSelected
                        )
                        .tag(bill.url)
                        .accessibilityAddTraits(.isButton)
                        // 打开的账单只靠底色区分，VoiceOver 要读出「已选中」。
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .contextMenu { BillMenu(bill: bill) { delete(bill) } }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(bill) }
                        }
                    }
                } header: {
                    if let group = section.group {
                        Text(group.title)
                    }
                }
                .headerProminence(.increased)
            }
        }
        .listStyle(.insetGrouped)
        // 没有账单时系统的列表画白底，会盖住这一栏的灰底，和右边的编辑区分不开。
        .scrollContentBackground(isSplit ? .hidden : .automatic)
    }

    /// 一层层推入时列表和账单不同时显示，不标选中。
    private var openBill: Binding<URL?> {
        Binding(
            get: { isSplit ? model.selectedBill : nil },
            set: { if let url = $0, url != model.selectedBill { model.selectedBill = url } })
    }
}
