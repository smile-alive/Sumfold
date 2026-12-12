import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(LibraryModel.self) private var model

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
                NavigationSplitView {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 180, ideal: 230)
                } content: {
                    BillList()
                        .navigationSplitViewColumnWidth(min: 240, ideal: 290)
                } detail: {
                    BillDetail()
                }
                // 标题和路径由 BillDetail 显示在编辑区工具栏里。
                .toolbar(removing: .title)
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

    private var chooseFolderButton: some View {
        Button("Choose Folder…") { model.isChoosingRoot = true }
            .buttonStyle(.borderedProminent)
    }
}

struct Sidebar: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section {
                Label("All Bills", systemImage: "doc.text")
                    .badge(model.allBills.count)
                    .tag(SidebarItem.allBills)
            }
            if let folders = model.tree?.folders, !folders.isEmpty {
                Section("Folders") {
                    ForEach(folders) { folder in
                        if folder.folders.isEmpty {
                            row(folder)
                        } else {
                            DisclosureGroup {
                                ForEach(folder.folders) { row($0) }
                            } label: {
                                row(folder)
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            // 和备忘录一样放在侧栏底部，和菜单栏的「新建文件夹」是同一个命令。
            Button("New Folder", systemImage: "plus.circle") { model.newFolder() }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
        .focusedValue(\.libraryItem, model.selectedFolder.map(LibraryItem.folder))
    }

    private func row(_ folder: Folder) -> some View {
        Label(folder.name, systemImage: "folder")
            .badge(model.folderTotals[folder.url].map { Text($0.result) })
            .tag(SidebarItem.folder(folder.url))
            .contextMenu { FolderMenu(folder: folder.url) }
    }
}

/// 按子文件夹分组、组内排序的规则见 docs/prd.md 3.3。
struct BillList: View {
    @Environment(LibraryModel.self) private var model
    /// 列表自己的选中。点列表空白处时 List 会把它清成 nil：这时立刻改回当前账单，高亮和编辑区都保留，和备忘录一样。
    /// 直接绑定 model 时只能拦住写入，List 内部仍是未选中，行的高亮会消失。
    @State private var selection: URL?

    var body: some View {
        @Bindable var model = model
        let groups = model.billGroups
        let titles = Bill.listTitles(groups.flatMap(\.bills))
        List(selection: $selection) {
            ForEach(groups) { group in
                if let name = group.name {
                    Section {
                        rows(group, titles: titles)
                    } header: {
                        HStack {
                            Text(name)
                            Spacer()
                            if let total = group.total { Text(total.result).monospacedDigit() }
                        }
                        // 第三级及更深的文件夹不在侧栏，只能在这里操作。
                        .contextMenu { FolderMenu(folder: group.id) }
                    }
                } else {
                    rows(group, titles: titles)
                }
            }
        }
        .overlay {
            if groups.isEmpty, model.tree != nil {
                ContentUnavailableView {
                    Label("No Bills", systemImage: "doc.text")
                } description: {
                    Text("This folder is empty.")
                } actions: {
                    Button("New Bill") { model.newBill() }
                }
            }
        }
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
        // 删除、移走、切换失败退回原账单都由 model 改 selectedBill，这里跟上。
        .onChange(of: model.selectedBill) { _, bill in selection = bill }
        .onChange(of: selection) { _, url in
            if let url {
                if url != model.selectedBill { model.selectedBill = url }
            } else if model.selectedBill != nil {
                selection = model.selectedBill
            }
        }
        .focusedValue(\.libraryItem, model.shownSelectedBill.map(LibraryItem.bill))
        .toolbar {
            Menu("View", systemImage: "line.3.horizontal.decrease.circle") {
                Picker("Sort By", selection: $model.sort) {
                    Text("Name").tag(BillSort.name)
                    Text("Amount").tag(BillSort.amount)
                    Text("Date Created").tag(BillSort.created)
                    Text("Date Modified").tag(BillSort.modified)
                    Text("Manual").tag(BillSort.manual)
                }
                .pickerStyle(.inline)
            }
            // ⌘N 已在文件菜单项上，这里再设快捷键会有歧义。
            Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
        }
    }

    /// - Parameter titles: `Bill.listTitles` 对整个列表的结果，重名要跨分组判断。
    private func rows(_ group: BillGroup, titles: [URL: String]) -> some View {
        let sort = model.sort
        return ForEach(group.bills) { bill in
            BillRow(bill: bill, title: titles[bill.url, default: bill.displayTitle], sort: sort)
                .tag(bill.url)
                .contextMenu { BillMenu(bill: bill) }
        }
        .onMove(
            perform: sort == .manual
                ? { source, destination in
                    var bills = group.bills
                    bills.move(fromOffsets: source, toOffset: destination)
                    model.reorder(group.bills, to: bills)
                } : nil)
    }
}

struct BillRow: View {
    let bill: Bill
    /// 重名时是文件名，见 `Bill.listTitles`。
    let title: String
    let sort: BillSort

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Spacer()
                if let total = bill.total {
                    Text(total.result)
                        .monospacedDigit()
                }
            }
            HStack(spacing: 6) {
                if let date {
                    Text(date)
                }
                Text(bill.preview)
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }

    /// 只有两种时间排序在副标题里显示对应的时间（docs/prd.md 3.3）。今天的显示时刻，更早的显示日期，和备忘录一样。
    private var date: String? {
        let date: Date
        switch sort {
        case .created: date = bill.created
        case .modified: date = bill.modified
        case .name, .amount, .manual: return nil
        }
        let today = Calendar.current.isDateInToday(date)
        return date.formatted(date: today ? .omitted : .numeric, time: today ? .shortened : .omitted)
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

/// 侧栏文件夹和账单列表分组标题共用的右键菜单。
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

/// 右键菜单里账单和文件夹共有的操作。账单没有重命名：文件名跟着首行标题走。
struct ItemActions: View {
    let model: LibraryModel
    let item: LibraryItem

    var body: some View {
        if let folder = item.folder {
            Button("Rename…") { model.beginRename(folder) }
        }
        MoveToMenu(model: model, item: item.url)
        Button("Show in Finder") { model.showInFinder(item.url) }
        Button("Export…") { model.exportItem(item.url) }
        Divider()
        Button("Move to Trash", role: .destructive) { model.trash(item.url) }
    }
}

/// 列出资料库根目录和全部文件夹，去掉 `item` 自己和它的子孙；它当前所在的文件夹置灰。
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

/// 编辑区。有无账单都保留工具栏，没有账单时置灰，和备忘录一样：这一列没有工具栏项，
/// 内容列的「New Bill」按钮会漂到窗口右边缘。
struct BillDetail: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        let document = model.document
        Group {
            if let document {
                BillEditor(document: document)
                    // 每个账单一个新的编辑器：撤销历史、滚动位置和压住的提示都不会带到别的账单。
                    .id(ObjectIdentifier(document))
            } else {
                ContentUnavailableView(
                    "No Bill Selected", systemImage: "doc.text",
                    description: Text("Select a bill, or press ⌘N to create one."))
            }
        }
        // 只用于窗口菜单和调度中心；分栏视图会把它从工具栏里去掉。
        .navigationTitle(document?.displayTitle ?? "Sumfold")
        .toolbar {
            // 分栏视图的系统标题和 .navigation 项不论由哪一列设置，都显示在内容列上方，
            // 会变成另一个文件夹列表的标题；docs/prd.md 3 要求标题和路径在编辑区上方，
            // 而这一列的第一个自动放置项正好在那里。
            ToolbarItem {
                if let document {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(document.displayTitle)
                            .font(.headline)
                        Text(model.displayPath(of: document.url.deletingLastPathComponent()))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                }
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                if let document {
                    ShareLink(item: document.url)
                } else {
                    Button("Share", systemImage: "square.and.arrow.up") {}
                        .disabled(true)
                }
                Menu("More", systemImage: "ellipsis.circle") {
                    if let document {
                        BillEditorMenu(document: document)
                    }
                }
                .disabled(document == nil)
            }
        }
    }
}

struct BillEditorMenu: View {
    @Environment(LibraryModel.self) private var model
    let document: BillDocument

    var body: some View {
        Button("Show in Finder") { model.showInFinder(document.url) }
        if let total = document.evaluation.total {
            Button("Copy Total \(total.result)") { model.copy(total.result) }
        } else {
            Button("Copy Total") {}
                .disabled(true)
        }
        Divider()
        Button("Move to Trash", role: .destructive) { model.trash(document.url) }
    }
}
