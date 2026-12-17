import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct FolderList: View {
    @Environment(LibraryModel.self) private var model
    @State private var folderToDelete: Folder?

    var body: some View {
        @Bindable var model = model
        Group {
            if model.tree == nil, let error = model.scanError {
                ContentUnavailableView {
                    Label("Can't Open the Library", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Settings") { model.isShowingSettings = true }
                        .buttonStyle(.borderedProminent)
                }
            } else if model.isSearching {
                BillListContent()
            } else {
                folders
            }
        }
        .navigationTitle("Folders")
        .committedSearchable($model.searchText, prompt: Text("Search All Bills"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Folder", systemImage: "folder.badge.plus") { model.newFolder() }
                    .disabled(model.tree == nil)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { model.isShowingSettings = true }
            }
            LibraryBottomBar(model: model)
        }
    }

    private var folders: some View {
        List {
            if let warning = model.rootWarning {
                Section {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.footnote)
                    Button("Choose Folder in Settings") { model.isShowingSettings = true }
                }
            }
            Section {
                NavigationLink(value: Route.bills(.allBills)) {
                    Label("All Bills", systemImage: "folder")
                        .badge(model.allBills.count)
                }
            }
            if let folders = model.tree?.folders, !folders.isEmpty {
                Section("Folders") {
                    OutlineGroup(folders, children: \.subfolders) { folder in
                        NavigationLink(value: Route.bills(.folder(folder.url))) {
                            Label(folder.name, systemImage: "folder")
                                .badge(folder.bills.count)
                        }
                        .contextMenu { FolderMenu(folder: folder.url) { folderToDelete = folder } }
                        .swipeActions {
                            // 不设 destructive：那样滑动后行会先被收起，确认前就像已经删掉了。
                            Button("Delete", systemImage: "trash") { folderToDelete = folder }
                                .tint(.red)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        // confirmationDialog 在 iPhone 上会画成盖住列表的气泡，这里用居中弹窗。
        .alert(
            "Delete \"\(folderToDelete?.name ?? "")\" and its bills?",
            isPresented: Binding(get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }),
            presenting: folderToDelete
        ) { folder in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { model.trash(folder.url) }
        }
    }
}

extension Folder {
    /// OutlineGroup 用 nil 区分叶节点和空文件夹。
    fileprivate var subfolders: [Folder]? { folders.isEmpty ? nil : folders }
}

/// 底部栏照「备忘录」：左边搜索，右边新建。
struct LibraryBottomBar: ToolbarContent {
    let model: LibraryModel

    var body: some ToolbarContent {
        DefaultToolbarItem(kind: .search, placement: .bottomBar)
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                .disabled(model.tree == nil)
        }
    }
}

struct BillListScreen: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage("BillViewMode") private var viewMode = BillViewMode.list
    let location: SidebarItem

    var body: some View {
        @Bindable var model = model
        BillListContent()
            .navigationTitle(title)
            .committedSearchable($model.searchText, prompt: Text("Search All Bills"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // 省略号留给系统溢出菜单，栏里放不下时会用到它。
                    Menu("View Options", systemImage: "line.3.horizontal.decrease") {
                        Picker("View", selection: $viewMode) {
                            Label("View as List", systemImage: "list.bullet").tag(BillViewMode.list)
                            Label("View as Gallery", systemImage: "square.grid.2x2").tag(BillViewMode.gallery)
                        }
                        .pickerStyle(.inline)
                        ListSettingsMenus(settings: $model.listSettings)
                        if case .folder(let folder) = location {
                            Section {
                                Button("New Folder…", systemImage: "folder.badge.plus") {
                                    model.newFolder(in: folder)
                                }
                                Button("Rename…", systemImage: "pencil") { model.beginRename(folder) }
                                MoveToMenu(model: model, item: folder)
                            }
                        }
                    }
                }
                LibraryBottomBar(model: model)
            }
    }

    private var title: String {
        guard case .folder(let url) = location else { return String(localized: "All Bills") }
        return model.folder(at: url)?.name ?? url.lastPathComponent
    }
}

/// 文件夹页搜索时也用它显示结果。
struct BillListContent: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage("BillViewMode") private var viewMode = BillViewMode.list

    var body: some View {
        let listing = model.billListing
        let sections = listing.sections
        let bills = sections.flatMap(\.bills)
        let titles = listing.titles
        let style = RowStyle(
            sort: model.listSettings.sort, showsFolder: model.isSearching || model.selectedFolder == nil)
        let delete = { (bill: Bill) in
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
                } else {
                    EmptyBillState(folderName: emptyFolderName, viewMode: viewMode, showsFolder: style.showsFolder)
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
        // 没有行的分组列表会画成白底，自己铺底色，和画廊一致。
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
    }

    /// nil 表示「全部账单」。
    private var emptyFolderName: String? {
        model.selectedFolder.map { model.folder(at: $0)?.name ?? $0.lastPathComponent }
    }
}

struct BillRow: View {
    let bill: Bill
    let title: String
    let style: RowStyle
    let folder: String

    var body: some View {
        BillRowLayout(title: title, amount: bill.total?.result, date: style.date(of: bill)) {
            BillRowDetail(showsFolder: style.showsFolder, folder: folder, preview: bill.preview)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 账单行第二行的说明：跨文件夹的列表显示所在文件夹，否则显示内容预览。
struct BillRowDetail: View {
    let showsFolder: Bool
    let folder: String
    let preview: String

    var body: some View {
        if showsFolder {
            // 不用 Label：列表行会给标签图标预留列宽，图标和文字隔得很开。
            HStack(spacing: 4) {
                Image(systemName: "folder")
                Text(folder)
            }
        } else {
            Text(preview)
        }
    }
}

struct BillSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(.primary)
            .textCase(nil)
    }
}

/// 空列表的占位行也用这套布局，保证和真实账单行一样大。
struct BillRowLayout<Detail: View>: View {
    let title: String
    let amount: String?
    let date: String
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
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
        .padding(.vertical, 2)
    }
}

/// 列表和画廊共用的空状态，贴顶放在账单会出现的位置。两种插图叠在同一块区域里，
/// 区域按较高的占位行定高，切换视图时下面的提示不会移动。
private struct EmptyBillState: View {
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
        let date = Date.now.formatted(date: .omitted, time: .shortened)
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

struct BillMenu: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill
    let delete: () -> Void

    var body: some View {
        if let total = bill.total {
            Button("Copy Total \(total.result)", systemImage: "doc.on.doc") { model.copyTotal(of: bill) }
        }
        MoveToMenu(model: model, item: bill.url)
        ShareLink(item: model.share(of: bill.url), preview: SharePreview(bill.displayTitle))
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}

extension View {
    func undoTrashBar() -> some View {
        modifier(UndoTrashBar())
    }
}

private struct UndoTrashBar: ViewModifier {
    @Environment(LibraryModel.self) private var model

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if let bill = model.pendingTrash {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark")
                            Text("Deleted \"\(bill.title)\"")
                                .lineLimit(1)
                            Spacer()
                            Button {
                                model.undoTrash()
                            } label: {
                                Text("Undo")
                                    .fontWeight(.semibold)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                        }
                        .padding(.leading, 20)
                        .padding(.trailing, 8)
                        .padding(.vertical, 4)
                        .glassEffect(in: .capsule)
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .background(TrashUndoResponder(undoManager: model.trashUndoManager))
                    }
                }
                .animation(.default, value: model.pendingTrash?.id)
            }
    }
}

/// 系统只向第一响应者要摇一摇撤销用的 UndoManager。列表页平时没有第一响应者，
/// 所以提示条显示期间放一个隐形视图接住。
private struct TrashUndoResponder: UIViewRepresentable {
    let undoManager: UndoManager

    func makeUIView(context: Context) -> ResponderView {
        let view = ResponderView()
        view.trashUndoManager = undoManager
        return view
    }

    func updateUIView(_ view: ResponderView, context: Context) {}

    final class ResponderView: UIView {
        var trashUndoManager: UndoManager?
        override var canBecomeFirstResponder: Bool { true }
        override var undoManager: UndoManager? { trashUndoManager }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // 搜索框正在输入时不抢焦点，否则键盘会收起。
            if window != nil, UIResponder.current == nil { becomeFirstResponder() }
        }
    }
}

struct FolderMenu: View {
    @Environment(LibraryModel.self) private var model
    let folder: URL
    let delete: () -> Void

    var body: some View {
        Button("New Bill", systemImage: "square.and.pencil") { model.newBill(in: folder) }
        Button("New Folder…", systemImage: "folder.badge.plus") { model.newFolder(in: folder) }
        Divider()
        Button("Rename…", systemImage: "pencil") { model.beginRename(folder) }
        MoveToMenu(model: model, item: folder)
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
    }
}
