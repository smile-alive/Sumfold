import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(LibraryModel.self) private var model
    @FocusState private var isSearchFocused: Bool
    @AppStorage("BillViewMode") private var viewMode = BillViewMode.list
    /// 列表和画廊用不同的分栏值隐藏侧栏，切换视图时只保留显隐状态。
    @State private var isSidebarHidden = false
    /// 等侧栏展开后再显示新建按钮，避免工具栏重排打断动画。
    @State private var isSidebarSettled = true

    var body: some View {
        @Bindable var model = model
        Group {
            if model.root == nil {
                ContentUnavailableView {
                    Label("Welcome to Sumfold", systemImage: "folder")
                } description: {
                    Text(
                        "Choose a folder as your library. Its subfolders are Sumfold's folders, and each .\(Library.billExtension) file in them is a bill."
                    )
                    Text("Keep it in iCloud Drive to sync across your Macs.")
                } actions: {
                    chooseFolderButton
                }
            } else if model.tree == nil, let error = model.scanError {
                ContentUnavailableView {
                    Label("Can't Open the Library", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    chooseFolderButton
                }
            } else {
                splitView
                    .task(id: isSidebarSettled) {
                        guard !isSidebarSettled else { return }
                        // 侧栏展开约需 250 ms，预留动画结束的时间。
                        try? await Task.sleep(for: .milliseconds(400))
                        isSidebarSettled = true
                    }
                    .onChange(of: viewMode) { model.galleryDocument = nil }
                    .searchable(text: $model.searchText, placement: .toolbar)
                    .searchFocused($isSearchFocused)
                    .onChange(of: model.isSearchFocusRequested, initial: true) { _, requested in
                        guard requested else { return }
                        isSearchFocused = true
                        model.isSearchFocusRequested = false
                    }
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .onDisappear { model.saveDocument() }
        .fileImporter(isPresented: $model.isChoosingRoot, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                if let message = model.chooseRoot(url) { model.errorMessage = message }
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .alert("Rename", item: $model.renaming) { folder in
            TextField("Name", text: $model.renameText)
            Button("Rename") { model.commitRename(folder) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't Complete the Action", item: $model.errorMessage) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
        .alert("Your latest changes to this bill couldn't be saved.", item: $model.unsavedSwitch) { unsaved in
            Button("Discard Changes", role: .destructive) { model.discardUnsavedChanges(andOpen: unsaved.target) }
            Button("Cancel", role: .cancel) {}
        } message: { unsaved in
            Text(unsaved.message)
        }
    }

    @ViewBuilder private var splitView: some View {
        let sidebar = Sidebar(showsNewFolder: !isSidebarHidden && isSidebarSettled)
            .navigationSplitViewColumnWidth(min: Sidebar.minWidth, ideal: 230)
        switch viewMode {
        case .list:
            NavigationSplitView(columnVisibility: columnVisibility(sidebarHidden: .doubleColumn)) {
                sidebar
            } content: {
                BillList()
                    .navigationSplitViewColumnWidth(min: 240, ideal: 290)
            } detail: {
                BillDetail(isInGallery: false)
            }
        case .gallery:
            NavigationSplitView(columnVisibility: columnVisibility(sidebarHidden: .detailOnly)) {
                sidebar
            } detail: {
                if let document = model.document, model.galleryDocument == ObjectIdentifier(document) {
                    BillDetail(isInGallery: true)
                } else {
                    BillList()
                }
            }
        }
    }

    private func columnVisibility(
        sidebarHidden: NavigationSplitViewVisibility
    )
        -> Binding<NavigationSplitViewVisibility>
    {
        Binding(
            get: { isSidebarHidden ? sidebarHidden : .all },
            set: { visibility in
                let hidden = visibility != .all
                if isSidebarHidden, !hidden { isSidebarSettled = false }
                isSidebarHidden = hidden
            })
    }

    private var chooseFolderButton: some View {
        Button("Choose Folder…") { model.isChoosingRoot = true }
            .buttonStyle(.borderedProminent)
    }
}

struct Sidebar: View {
    /// 窗口控件和侧栏按钮约占 186 pt。宽度不足时，工具栏会反复切换溢出状态。
    static let minWidth: CGFloat = 200

    @Environment(LibraryModel.self) private var model
    /// SwiftUI 收起侧栏时不会自动隐藏工具栏按钮。
    let showsNewFolder: Bool

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section {
                Label("All Bills", systemImage: "folder")
                    .badge(model.allBills.count)
                    .tag(SidebarItem.allBills)
            }
            if let folders = model.tree?.folders, !folders.isEmpty {
                Section("Folders") {
                    OutlineGroup(folders, children: \.subfolders) { row($0) }
                }
            }
        }
        .toolbar {
            if showsNewFolder {
                ToolbarItem {
                    Button("New Folder", systemImage: "folder.badge.plus") { model.newFolder() }
                        .help("New Folder")
                }
            }
        }
        .focusedValue(\.libraryItem, model.selectedFolder.map(LibraryItem.folder))
    }

    private func row(_ folder: Folder) -> some View {
        Label(folder.name, systemImage: "folder")
            .badge(folder.bills.count)
            .tag(SidebarItem.folder(folder.url))
            .contextMenu { FolderMenu(folder: folder.url) }
    }
}

extension Folder {
    /// OutlineGroup 用 nil 区分叶节点和空文件夹。
    fileprivate var subfolders: [Folder]? { folders.isEmpty ? nil : folders }
}

enum BillViewMode: String {
    case list, gallery
}

struct BillList: View {
    @Environment(LibraryModel.self) private var model
    /// 点击空白处会清除 List 的高亮。保留本地选中项，才能恢复高亮。
    @State private var selection: URL?

    @AppStorage("BillViewMode") private var viewMode = BillViewMode.list

    var body: some View {
        @Bindable var model = model
        let sections = model.billSections
        let bills = sections.flatMap(\.bills)
        let titles = Bill.listTitles(bills)
        let row = RowStyle(
            sort: model.listSettings.effectiveSort,
            showsFolder: model.isSearching || model.selectedFolder == nil)
        Group {
            switch viewMode {
            // 空列表首次插入多行内容时会沿用单行高度，截掉后两行。
            case .list where model.tree != nil:
                List(selection: $selection) {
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
                } else {
                    ContentUnavailableView {
                        Label("No Bills", systemImage: "doc.text")
                    } actions: {
                        Button("New Bill") { model.newBill() }
                    }
                }
            }
        }
        .navigationTitle(locationName)
        .navigationSubtitle("\(bills.count) bills")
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
                ToolbarItem { ShareButton(bill: model.shownSelectedBill) }
            }
        }
    }

    private var viewOptions: some View {
        @Bindable var model = model
        return Menu("View Options", systemImage: "ellipsis") {
            Picker("View", selection: $viewMode) {
                Label("View as List", systemImage: "list.bullet").tag(BillViewMode.list)
                Label("View as Gallery", systemImage: "square.grid.2x2").tag(BillViewMode.gallery)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            ListSettingsMenus(settings: $model.listSettings)
        }
        .menuIndicator(.hidden)
    }

    private var locationName: String {
        if model.isSearching { return String(localized: "Search Results") }
        if let url = model.selectedFolder { return model.folder(at: url)?.name ?? url.lastPathComponent }
        return String(localized: "All Bills")
    }
}

private struct ListIdentity: Hashable {
    var location: SidebarItem?
    var isSearching: Bool
    var isEmpty: Bool
}

struct ListSettingsMenus: View {
    @Binding var settings: ListSettings

    var body: some View {
        let sort = settings.effectiveSort
        Menu("Sort By") {
            Picker("Sort By", selection: $settings.sort) {
                Text("Default (Date Edited)").tag(BillSort?.none)
                Text("Date Edited").tag(BillSort?.some(.modified))
                Text("Date Created").tag(BillSort?.some(.created))
                Text("Title").tag(BillSort?.some(.title))
                Text("Amount").tag(BillSort?.some(.amount))
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Order", selection: $settings.reversed) {
                switch sort {
                case .modified, .created:
                    Text("Newest First").tag(false)
                    Text("Oldest First").tag(true)
                case .title:
                    Text("Ascending").tag(false)
                    Text("Descending").tag(true)
                case .amount:
                    Text("Largest First").tag(false)
                    Text("Smallest First").tag(true)
                }
            }
            .pickerStyle(.inline)
        }
        Menu("Group By Date") {
            Picker("Group By Date", selection: $settings.groupsByDate) {
                Text("Default (On)").tag(Bool?.none)
                Text("On").tag(Bool?.some(true))
                Text("Off").tag(Bool?.some(false))
            }
            .pickerStyle(.inline)
        }
        .disabled(!sort.groupsByDate)
    }
}

struct RowStyle {
    var sort: BillSort
    var showsFolder: Bool

    func date(of bill: Bill) -> String {
        let date = sort.date(of: bill)
        let today = Calendar.current.isDateInToday(date)
        return date.formatted(date: today ? .omitted : .numeric, time: today ? .shortened : .omitted)
    }
}

extension DateGroup {
    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .yesterday: String(localized: "Yesterday")
        case .previous7Days: String(localized: "Previous 7 Days")
        case .previous30Days: String(localized: "Previous 30 Days")
        case .month(let month): Calendar.current.standaloneMonthSymbols[month - 1]
        case .year(let year):
            Calendar.current.date(from: DateComponents(year: year)).map { $0.formatted(.dateTime.year()) }
                ?? "\(year)"
        }
    }
}

struct BillRow: View {
    let bill: Bill
    let title: String
    let style: RowStyle
    let folder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if let total = bill.total {
                    Text(total.result)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                Text(style.date(of: bill))
                    .layoutPriority(1)
                Group {
                    if style.showsFolder {
                        Label(folder, systemImage: "folder")
                    } else {
                        Text(bill.preview)
                    }
                }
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

struct BillGallery: View {
    @Environment(LibraryModel.self) private var model
    let sections: [BillSection]
    let titles: [URL: String]
    let style: RowStyle

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 20, alignment: .top)],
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
            Text(bill.text.split(separator: "\n", omittingEmptySubsequences: false).prefix(14).joined(separator: "\n"))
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
            Text(titles[bill.url, default: bill.displayTitle])
                .font(.title3)
                .lineLimit(1)
            Text(style.date(of: bill))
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

struct BillMenu: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill

    var body: some View {
        if let total = bill.total {
            Button("Copy Total \(total.result)") { model.copyTotal(of: bill) }
        } else {
            Button("Copy Total") {}
                .disabled(true)
        }
        Divider()
        ItemActions(model: model, item: .bill(bill.url))
    }
}

struct FolderMenu: View {
    @Environment(LibraryModel.self) private var model
    let folder: URL

    var body: some View {
        Button("New Bill") { model.newBill(in: folder) }
        Button("New Folder") { model.newFolder(in: folder) }
        Divider()
        ItemActions(model: model, item: .folder(folder))
    }
}

struct ItemActions: View {
    let model: LibraryModel
    let item: LibraryItem

    var body: some View {
        if let folder = item.folder {
            Button("Rename…") { model.beginRename(folder) }
        }
        MoveToMenu(model: model, item: item.url)
        Button("Export…") { model.exportItem(item.url) }
        Divider()
        Button("Move to Trash", role: .destructive) { model.trash(item.url) }
    }
}

/// 菜单栏拿不到视图环境里的模型，调用方需显式传入。
struct MoveToMenu: View {
    let model: LibraryModel
    let item: URL

    var body: some View {
        Menu("Move To") {
            if let tree = model.tree {
                ForEach(Library.moveDestinations(for: item, in: tree)) { folder in
                    Button(model.displayPath(of: folder.url)) { model.move(item, into: folder.url) }
                        .disabled(Library.isCurrentFolder(folder.url, of: item))
                }
            }
        }
    }
}

extension FocusedValues {
    /// 编辑区获得焦点时为 nil，保留 Cmd+Delete 删除到行首的行为。
    @Entry var libraryItem: LibraryItem?
}

struct ShareButton: View {
    let bill: URL?

    var body: some View {
        if let bill {
            ShareLink(item: bill)
        } else {
            Button("Share", systemImage: "square.and.arrow.up") {}
                .disabled(true)
        }
    }
}

struct BillDetail: View {
    @Environment(LibraryModel.self) private var model
    let isInGallery: Bool

    var body: some View {
        let document = model.document
        Group {
            if let document {
                BillEditor(document: document)
                    // 切换账单时隔离撤销历史、滚动位置和延迟提示。
                    .id(ObjectIdentifier(document))
            } else {
                Color.clear
            }
        }
        // 留空以免画廊打开账单后工具栏显示应用名。
        .navigationTitle("")
        .toolbar {
            if isInGallery {
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left") { model.galleryDocument = nil }
                        .help("Back to Gallery")
                }
            }
            // 文件菜单已绑定 Cmd+N，重复绑定会产生歧义。
            ToolbarItem {
                Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                    .disabled(model.tree == nil)
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                ShareButton(bill: document?.url)
                Menu("More", systemImage: "ellipsis") {
                    if let document {
                        BillEditorMenu(document: document)
                    }
                }
                .menuIndicator(.hidden)
                .disabled(document == nil)
            }
        }
    }
}

struct BillEditorMenu: View {
    @Environment(LibraryModel.self) private var model
    let document: BillDocument

    var body: some View {
        if let total = document.evaluation.total.fileTotal {
            Button("Copy Total \(total.result)") { model.copy(total.result) }
        } else {
            Button("Copy Total") {}
                .disabled(true)
        }
        Divider()
        Button("Move to Trash", role: .destructive) { model.trash(document.url) }
    }
}
