import SumfoldLibrary
import SwiftUI

struct BillList: View {
    @Environment(LibraryModel.self) private var model
    /// 点击空白处会清除 List 的高亮。保留本地选中项，才能恢复高亮。
    @State private var selection: URL?

    @AppStorage(BillViewMode.storageKey) private var viewMode = BillViewMode.list

    var body: some View {
        @Bindable var model = model
        let listing = model.billListing
        let sections = listing.sections
        let bills = sections.flatMap(\.bills)
        let titles = listing.titles
        let row = RowStyle(
            sort: model.listSettings.sort,
            showsFolder: model.isSearching || model.selectedFolder == nil)
        Group {
            switch viewMode {
            // 空列表首次插入多行内容时会沿用单行高度，截掉后两行。
            case .list where model.tree != nil:
                List(selection: $selection) {
                    // 占位行放进 List 本身，尺寸和缩进才与真实账单行一致。
                    if bills.isEmpty, !model.isSearching {
                        EmptyBillRows(folderName: emptyFolderName)
                    }
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.bills) { bill in
                                BillRow(
                                    bill: bill, title: titles[bill.url, default: bill.displayTitle], style: row,
                                    folder: model.displayPath(of: bill.url.deletingLastPathComponent())
                                )
                                .tag(bill.url)
                                .contextMenu { BillMenu(bill: bill) }
                                // 分隔线画在首行，避免和吸顶标题的底线重叠。
                                .overlay(alignment: .top) {
                                    if bill.url == section.bills.first?.url, section.id != sections.first?.id,
                                        selection != bill.url
                                    {
                                        Divider()
                                    }
                                }
                            }
                        } header: {
                            if let group = section.group {
                                Text(group.title)
                                    .font(.title3.bold())
                                    .foregroundStyle(.primary)
                                    .padding(.bottom, 6)
                                    .listRowSeparator(.hidden)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                // 切换位置后重建列表，避免复用旧行高。
                .id(
                    ListIdentity(
                        location: model.sidebarSelection, isSearching: model.isSearching, isEmpty: bills.isEmpty))
            case .list:
                Color.clear
            case .gallery:
                BillGallery(sections: sections, titles: titles, style: row)
            }
        }
        .overlay {
            if bills.isEmpty, model.tree != nil {
                if model.isSearching {
                    ContentUnavailableView.search(text: model.searchText)
                } else if viewMode == .gallery {
                    VStack(spacing: 28) {
                        EmptyCardStack()
                        EmptyBillMessage(folderName: emptyFolderName)
                    }
                }
            }
        }
        .navigationTitle(locationName)
        .navigationSubtitle(String(appLocalized: "\(bills.count) bills"))
        .safeAreaInset(edge: .bottom) {
            // 扫描失败时列表仍显示上一次的快照。
            if let error = model.scanError {
                Label("This list may be out of date: \(error)", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.bar)
            }
        }
        .onAppear { selection = model.selectedBill }
        .onChange(of: model.selectedBill) { _, bill in selection = bill }
        .onChange(of: selection) { _, url in
            if let url, url != model.selectedBill { model.selectedBill = url }
            // 保存失败时模型会同步恢复原选中项，onChange 看不到这次回退。
            if selection != model.selectedBill { selection = model.selectedBill }
        }
        .focusedValue(\.libraryItem, model.shownSelectedBill.map(LibraryItem.bill))
        .toolbar {
            switch viewMode {
            case .list:
                ToolbarItem { viewOptions }
            case .gallery:
                ToolbarSpacer(.flexible)
                ToolbarItemGroup {
                    viewOptions
                    Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                }
                ToolbarSpacer(.fixed)
                ToolbarItem { ShareButton(model: model, bill: model.shownSelectedBill) }
            }
        }
    }

    private var viewOptions: some View {
        // 同一个窗口的工具栏里还有账单的「更多」菜单，两个省略号分不清。
        Menu("View Options", systemImage: "line.3.horizontal.decrease") {
            ViewOptionsMenu(model: model)
        }
        .menuIndicator(.hidden)
    }

    private var locationName: String {
        if model.isSearching { return String(appLocalized: "Search Results") }
        if let url = model.selectedFolder { return model.folder(at: url)?.name ?? url.lastPathComponent }
        return String(appLocalized: "All Bills")
    }

    /// nil 表示「全部账单」。
    private var emptyFolderName: String? {
        model.selectedFolder.map { _ in locationName }
    }
}

/// 工具栏的「显示选项」和菜单栏的「显示」共用。菜单栏拿不到视图环境，模型显式传入。
struct ViewOptionsMenu: View {
    @Bindable var model: LibraryModel
    @AppStorage(BillViewMode.storageKey) private var viewMode = BillViewMode.list

    var body: some View {
        Picker(String(appLocalized: "View"), selection: $viewMode) {
            Label(String(appLocalized: "View as List"), systemImage: "list.bullet").tag(BillViewMode.list)
            Label(String(appLocalized: "View as Gallery"), systemImage: "square.grid.2x2").tag(BillViewMode.gallery)
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        ListSettingsMenus(settings: $model.listSettings)
    }
}

/// 用淡化的占位行提示账单会出现在哪里。
private struct EmptyBillRows: View {
    let folderName: String?

    /// 占位样式对中文只量出部分字宽，示例文字用拉丁字符。
    private static let samples = [
        (title: "Monthly bills", amount: "5,123.45 CNY", detail: "Rent = ¥4800"),
        (title: "Coffee", amount: "39.80 USD", detail: "Latte $5.20 × 2"),
        (title: "Year-end trip", amount: "12,400.00 CNY", detail: "Flights ¥2380"),
    ]

    var body: some View {
        let date = Date.now.formatted(
            Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLanguage.shared.locale))
        ForEach(Self.samples.indices, id: \.self) { index in
            let sample = Self.samples[index]
            BillRowLayout(title: sample.title, amount: sample.amount, date: date) {
                Text(verbatim: sample.detail)
            }
            .redacted(reason: .placeholder)
            .opacity([1, 0.6, 0.3][index])
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .listRowSeparator(.hidden)
            .listRowBackground(
                index == 0
                    ? RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .padding(.horizontal, 10) : nil)
        }
        EmptyBillMessage(folderName: folderName)
            .frame(maxWidth: .infinity)
            .padding(.top, 32)
            .listRowSeparator(.hidden)
    }
}

private struct ListIdentity: Hashable {
    var location: SidebarItem?
    var isSearching: Bool
    var isEmpty: Bool
}
