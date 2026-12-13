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
    /// 新建文件夹按钮缩到 0 后才从工具栏移除，展开侧栏时先放回再放大。
    @State private var newFolderScale: CGFloat = 1
    @State private var isNewFolderHidden = false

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
                    .task(id: isSidebarHidden) {
                        guard !isSidebarHidden, isNewFolderHidden else { return }
                        // 侧栏还没展开时放回按钮，工具栏会因宽度不足重排。展开约需 250 ms。
                        try? await Task.sleep(for: .milliseconds(300))
                        guard !Task.isCancelled else { return }
                        isNewFolderHidden = false
                        withAnimation(.spring(duration: 0.3, bounce: 0.25)) { newFolderScale = 1 }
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
        .alert(folderNamingTitle, item: $model.folderNaming) { naming in
            TextField("Name", text: $model.folderName)
            switch naming {
            case .create: Button("Create") { model.commitFolderName(naming) }
            case .rename: Button("Rename") { model.commitFolderName(naming) }
            }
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
        let sidebar = Sidebar(newFolderScale: newFolderScale, isNewFolderHidden: isNewFolderHidden)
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
                guard hidden != isSidebarHidden else { return }
                isSidebarHidden = hidden
                guard hidden else { return }
                withAnimation(.easeIn(duration: 0.12)) {
                    newFolderScale = 0
                } completion: {
                    if isSidebarHidden { isNewFolderHidden = true }
                }
            })
    }

    private var folderNamingTitle: LocalizedStringKey {
        if case .create = model.folderNaming { "New Folder" } else { "Rename" }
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
    @Environment(\.appearsActive) private var appearsActive
    /// SwiftUI 收起侧栏时不会自动隐藏工具栏按钮。
    let newFolderScale: CGFloat
    let isNewFolderHidden: Bool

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
            ToolbarItem {
                Button("New Folder", systemImage: "folder.badge.plus") { model.newFolder() }
                    .help("New Folder")
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 15))
                    // 自绘按钮不会跟系统工具栏一样在窗口失焦时变灰。
                    .foregroundStyle(appearsActive ? .primary : .tertiary)
                    // 与工具栏里边栏按钮的玻璃圆底同尺寸。
                    .frame(width: 36, height: 36)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .scaleEffect(newFolderScale)
                    .opacity(newFolderScale)
            }
            // 工具栏共享的玻璃底不随 scaleEffect 缩放，改由按钮自己画。
            .sharedBackgroundVisibility(.hidden)
            .hidden(isNewFolderHidden)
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

    /// nil 表示「全部账单」。
    private var emptyFolderName: String? {
        model.selectedFolder.map { _ in locationName }
    }
}

/// 淡化的占位行提示账单会出现在哪里，比单个图标更像列表本身。
private struct EmptyBillRows: View {
    let folderName: String?

    /// 占位样式对中文只量出部分字宽，示例文字用拉丁字符。
    private static let samples = [
        (title: "Monthly bills", amount: "5,123.45 CNY", detail: "Rent = ¥4800"),
        (title: "Coffee", amount: "39.80 USD", detail: "Latte $5.20 × 2"),
        (title: "Year-end trip", amount: "12,400.00 CNY", detail: "Flights ¥2380"),
    ]

    var body: some View {
        let date = Date.now.formatted(date: .numeric, time: .omitted)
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

/// 画廊为空时的插图：一叠错开的空白账单卡片。
private struct EmptyCardStack: View {
    var body: some View {
        ZStack {
            card.rotationEffect(.degrees(-8)).opacity(0.55)
            card.rotationEffect(.degrees(7)).opacity(0.75)
            card
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        line(70)
                        line(100)
                        line(84)
                        Capsule().fill(.tint.opacity(0.2)).frame(width: 46, height: 5)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                }
                .shadow(color: .black.opacity(0.08), radius: 6, y: 4)
                .offset(y: 4)
        }
        .frame(width: 200, height: 130)
        .accessibilityHidden(true)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.background)
            .strokeBorder(.separator)
            .frame(width: 140, height: 105)
    }

    private func line(_ width: CGFloat) -> some View {
        Capsule().fill(.quaternary).frame(width: width, height: 5)
    }
}

private struct EmptyBillMessage: View {
    @Environment(LibraryModel.self) private var model
    /// nil 表示「全部账单」。
    let folderName: String?

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Group {
                    if let folderName {
                        Text("No bills in “\(folderName)” yet")
                    } else {
                        Text("No bills yet")
                    }
                }
                .font(.headline)
                Text("New bills will appear here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            Button {
                model.newBill()
            } label: {
                HStack(spacing: 6) {
                    Label("New Bill", systemImage: "plus")
                    // 快捷键由菜单里的「新建账单」提供，这里只做提示。
                    Text(verbatim: "⌘N").foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 24)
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
        let sort = settings.sort
        Menu("Sort By") {
            Picker("Sort By", selection: $settings.sort) {
                Text("Date Edited").tag(BillSort.modified)
                Text("Date Created").tag(BillSort.created)
                Text("Title").tag(BillSort.title)
                Text("Amount").tag(BillSort.amount)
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
                Text("On").tag(true)
                Text("Off").tag(false)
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
        BillRowLayout(title: title, amount: bill.total?.result, date: style.date(of: bill)) {
            if style.showsFolder {
                Label(folder, systemImage: "folder")
            } else {
                Text(bill.preview)
            }
        }
    }
}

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
