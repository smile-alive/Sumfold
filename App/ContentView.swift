import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(LibraryModel.self) private var model
    @FocusState private var isSearchFocused: Bool
    @AppStorage("BillViewMode") private var viewMode = BillViewMode.list
    /// 列表和画廊的分栏数不同，侧栏收起时的取值也不同，这里只记侧栏是否收起，切换视图时保持。
    @State private var isSidebarHidden = false
    /// 展开侧栏时先为 false，动画走完再显示新建文件夹按钮：显示按钮要重排工具栏，主线程会卡几十毫秒，
    /// 落在动画中间时剩下的帧全部丢掉，侧栏直接跳到终点。收起时按钮随 isSidebarHidden 立即隐藏。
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
                        // 实测展开动画约 250ms，留出余量。
                        try? await Task.sleep(for: .milliseconds(400))
                        isSidebarSettled = true
                    }
                    .onChange(of: viewMode) { model.galleryDocument = nil }
                    // 搜索全部账单，照备忘录放在编辑区工具栏右端。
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
        // 关窗口后模型和待执行的自动保存仍然存在，这里还是立即保存。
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

    /// 列表视图三栏；画廊视图和备忘录一样没有编辑区，画廊占满内容区，双击卡片后编辑区替换画廊。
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
                // 和 isSidebarHidden 在同一次更新里改，展开动画的第一帧就不带按钮。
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
    /// 侧栏上方的工具栏要放下红绿灯、新建文件夹和侧栏开关，约 186pt。放不下时工具栏会在溢出和不溢出之间
    /// 来回重排，CPU 占满、搜索栏缩成按钮。
    static let minWidth: CGFloat = 200

    @Environment(LibraryModel.self) private var model
    /// 侧栏收起时新建文件夹按钮跟着隐藏，和备忘录一样；SwiftUI 放在侧栏里的工具栏项目不会自己隐藏。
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
        // 照备忘录放在侧边栏工具栏里，挨着侧边栏开关。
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

    /// 数量只算直接放在文件夹里的账单，和点开后的列表一致。
    private func row(_ folder: Folder) -> some View {
        Label(folder.name, systemImage: "folder")
            .badge(folder.bills.count)
            .tag(SidebarItem.folder(folder.url))
            .contextMenu { FolderMenu(folder: folder.url) }
    }
}

extension Folder {
    /// 给 OutlineGroup 用：没有子文件夹时为 nil，行前不显示展开箭头。
    fileprivate var subfolders: [Folder]? { folders.isEmpty ? nil : folders }
}

/// 内容列的显示方式，所有位置共用一个，见 docs/prd.md 3.3。
enum BillViewMode: String {
    case list, gallery
}

struct BillList: View {
    @Environment(LibraryModel.self) private var model
    /// 列表自己的选中。点列表空白处时 List 会把它清成 nil，这时立刻改回当前账单，高亮和编辑区都保留，
    /// 和备忘录一样。直接绑定 model 时只能拦住写入，List 内部仍是未选中，行的高亮会消失。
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
            // 扫描完成前不建列表：空列表建好后再插入的行按单行固定高度显示，第二、三行会被截掉。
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
                                // 系统画在标题上的线会随标题吸顶，和吸顶标题自带的底线叠成深线，所以改画在每组第一行顶上。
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
                // 默认样式在分栏视图里按侧栏处理；inset 和备忘录的列表一样：行左右留白、圆角选中。
                .listStyle(.inset)
                // 同一个 List 换内容时沿用旧行高，标题被压扁、行被截断，所以换位置时重建。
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
        // 分栏视图把内容列的标题和副标题显示在这一列上方，和备忘录一样。
        .navigationTitle(locationName)
        .navigationSubtitle("\(bills.count) bills")
        .safeAreaInset(edge: .bottom) {
            // 树是上一次成功扫描的结果；根目录没了时整个窗口换成「无法打开资料库」，走不到这里。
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
            // 当前账单存不了盘时模型不切换，selectedBill 在同一次更新里改了又改回，上面的 onChange 看不到变化，
            // 所以在这里让高亮回到实际打开的账单。点空白处取消选中也一样回去。
            if selection != model.selectedBill { selection = model.selectedBill }
        }
        .focusedValue(\.libraryItem, model.shownSelectedBill.map(LibraryItem.bill))
        .toolbar {
            switch viewMode {
            case .list:
                ToolbarItem { viewOptions }
            case .gallery:
                // 画廊占满内容区时没有编辑区工具栏，新建和分享放在这里，排在右侧，和备忘录一样。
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

/// `…` 菜单里的排序和分组，作用于当前位置，见 docs/prd.md 3.3。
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
        // 和备忘录一样，按标题或金额排序时不分组。
        .disabled(!sort.groupsByDate)
    }
}

/// 列表行和画廊卡片共用的显示方式。
struct RowStyle {
    /// 行上显示这个排序用的日期；按标题或金额排序时显示编辑日期。
    var sort: BillSort
    /// 「全部账单」和搜索结果的账单来自不同文件夹，行上标出所在文件夹。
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
        // 不指定时系统取 Label 的文字起点，行间线跟着文件夹名缩进，长短不一。
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .padding(.vertical, 7)
        .padding(.leading, 14)
        .padding(.trailing, 4)
    }
}

/// 画廊视图：卡片上是正文开头几行的缩略，下面是标题和日期，和备忘录一样。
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
        // 能拿到键盘焦点，菜单栏的移到废纸篓等命令才作用于选中的卡片。
        .focusable()
        .focusEffectDisabled()
        // 双击之外，键盘用回车打开选中的卡片。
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
            // 和备忘录的画廊一样只有标题和日期，不标所在文件夹。
            Text(style.date(of: bill))
                .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        // 单击立即选中，不等双击判定；双击打开，和备忘录一样。
        .onTapGesture(count: 2) { model.openInGallery(bill.url) }
        .simultaneousGesture(TapGesture().onEnded { model.selectedBill = bill.url })
        // 手势对 VoiceOver 不可见：整张卡片读成一个按钮，默认动作打开。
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

/// 账单没有重命名，因为文件名跟着首行标题走。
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

/// 右键菜单和菜单栏共用，菜单栏里拿不到环境里的模型，所以直接传进来。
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
    /// 键盘焦点在侧栏或账单列表时菜单栏命令作用的对象。焦点在编辑区时为 nil，⌘⌫ 才会留给编辑区删到行首。
    @Entry var libraryItem: LibraryItem?
}

/// 编辑区。有无账单都保留工具栏，没有账单时置灰，和备忘录一样。
/// 编辑区和画廊共用的分享按钮，没有账单时置灰。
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
    /// 从画廊打开时编辑区占满内容区，左上角有返回画廊的按钮。
    let isInGallery: Bool

    var body: some View {
        let document = model.document
        Group {
            if let document {
                BillEditor(document: document)
                    // 每个账单使用新的编辑器，撤销历史、滚动位置和压住的提示都不会带到别的账单。
                    .id(ObjectIdentifier(document))
            } else {
                Color.clear
            }
        }
        // 画廊打开账单时这一列是唯一的详情列，否则工具栏会显示应用名。
        .navigationTitle("")
        .toolbar {
            if isInGallery {
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left") { model.galleryDocument = nil }
                        .help("Back to Gallery")
                }
            }
            // 这一列的第一个自动放置项在编辑区左端，和备忘录的新建按钮一样。
            // ⌘N 已在文件菜单项上，这里再设快捷键会有歧义。
            ToolbarItem {
                Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                    .disabled(model.tree == nil)
            }
            // 分享和更多跟在新建按钮后面靠左。三栏时搜索栏前面总有一段弹性空白，靠右会被它隔在中间。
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
