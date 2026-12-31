import SumfoldLibrary
import SwiftUI

struct RootView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// 只在分栏外读：分栏里每一栏都可能拿到 compact。
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var compactColumn = Self.listColumn
    /// 系统默认在内屏竖放时收起左栏，没打开账单就是一片空白，所以指定两栏。
    @State private var columns = NavigationSplitViewVisibility.doubleColumn
    /// iPad 窗口放得下文件夹、列表和账单三栏。
    @State private var fitsThreeColumns = false
    /// 用户在三栏时收起了文件夹栏。窗口变窄或转屏再回来，仍然收着。
    @State private var isFolderColumnHidden = false
    @State private var isShowingFolders = true
    /// 窄屏返回列表时，关掉的账单留到页面滑走，否则会先变成白板再滑出去。
    @State private var shownBill: BillDocument?

    /// iPad 的列表自成一栏，iPhone 的列表在左栏的栈里。
    private static let listColumn = UIDevice.isPad ? NavigationSplitViewColumn.content : .sidebar

    var body: some View {
        @Bindable var model = model
        // 宽窄屏共用一个分栏，切换时编辑区不重建，撤销历史和滚动位置都在。
        Group {
            if UIDevice.isPad {
                NavigationSplitView(columnVisibility: iPadColumns, preferredCompactColumn: $compactColumn) {
                    FolderList(selection: selectedLocation)
                        // 再窄的话，窗口按钮旁边放不下新建文件夹和设置。
                        .navigationSplitViewColumnWidth(min: 260, ideal: 260)
                } content: {
                    BillListScreen(location: model.sidebarSelection ?? .allBills)
                        .groupedBackground()
                        .navigationSplitViewColumnWidth(min: 300, ideal: 320)
                } detail: {
                    bill
                }
            } else {
                NavigationSplitView(columnVisibility: iPhoneColumns, preferredCompactColumn: $compactColumn) {
                    library
                } detail: {
                    bill
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .environment(\.isSplit, !isCollapsed)
        .onGeometryChange(for: Bool.self) {
            // 三栏时账单至少有 500pt，按键栏的键才够 44pt 宽。
            $0.size.width >= 1100
        } action: {
            fitsThreeColumns = $0
            columns = defaultColumns
        }
        // 宽屏时也同步，变窄时账单页已经在栈顶，不会先露出列表再推入账单。
        .onChange(of: isBillOpen, initial: true) { _, isOpen in
            compactColumn = isOpen ? .detail : Self.listColumn
            // 列表收起时关掉账单，屏幕上会什么都没有。
            if !isOpen, columns == .detailOnly { columns = defaultColumns }
        }
        .onChange(of: openBill.map(ObjectIdentifier.init), initial: true) {
            if openBill != nil || !isCollapsed { shownBill = openBill }
        }
        .onChange(of: isCollapsed) {
            // 搜索时开合，或者编辑时合上、在后台展开，系统会收起左栏。
            columns = defaultColumns
            if !isBillOpen { shownBill = nil }
        }
        // 列表不在屏幕上时先露出来，再由列表页激活搜索框。
        .onChange(of: model.isSearchFocusRequested) {
            guard model.isSearchFocusRequested else { return }
            if isCollapsed {
                model.selectedBill = nil
                compactColumn = Self.listColumn
            } else if columns == .detailOnly {
                columns = defaultColumns
            }
        }
        // 栈里从账单页返回时关掉账单。分栏时编辑区一直在，不用关。
        .onChange(of: compactColumn) { _, column in
            if isCollapsed, column != .detail, isBillOpen { model.selectedBill = nil }
        }
        // 窄屏上用户去了别处后，打开失败的账单不能在恢复可读时突然推入。
        // 只清它，不动选中项：新建账单会同时清空搜索词和设置选中项。
        .onChange(of: model.searchText) {
            if isCollapsed { model.failedBill = nil }
        }
        // 换了账单库，旧库的文件夹页已无意义。
        .onChange(of: model.openCount) { isShowingFolders = true }
        // 正在看的文件夹被删掉后退回根页。
        .onChange(of: model.sidebarSelection) { old, new in
            if case .folder = old, new == .allBills { isShowingFolders = true }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            // 自动保存要等半秒，切换 app 或拉下控制中心时立即保存。
            case .inactive: Task { await model.saveDocument() }
            // 挂着文件监听进入后台可能被系统终止，见 `FileCoordinationWatcher`。
            case .background:
                model.finishBeforeSuspending()
                model.stopWatching()
            // 重新监听时会扫描一次，补上离开期间的外部改动。
            case .active: model.startWatching()
            @unknown default: break
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.ratesModel.refreshIfNeeded() }
        }
        .sheet(isPresented: $model.isShowingSettings) { SettingsView().limitedTypeSize() }
        .libraryAlerts()
    }

    private var bill: some View {
        ZStack {
            if let shownBill {
                BillScreen(document: shownBill, isLibraryHidden: !isCollapsed && columns == .detailOnly)
                    // 切换账单时重建编辑区和它的状态，隔离撤销历史、滚动位置和光标行结果。
                    .id(ObjectIdentifier(shownBill))
            }
        }
        .onDisappear {
            if !isBillOpen { shownBill = nil }
        }
        // 内屏竖放时右边只剩约 350pt，低于系统默认的最小宽度，左栏会浮在账单上面。
        .navigationSplitViewColumnWidth(min: 320, ideal: 360)
    }

    private var defaultColumns: NavigationSplitViewVisibility {
        fitsThreeColumns && !isFolderColumnHidden ? .all : .doubleColumn
    }

    /// 只有收放边栏时系统才会写入，所以在这里记住用户的选择。
    private var iPadColumns: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { columns },
            set: {
                columns = $0
                if fitsThreeColumns, !isCollapsed { isFolderColumnHidden = $0 != .all }
            })
    }

    /// 收起左栏时顶栏按这个节奏长高，汇率提示同步让出它那一行，正文才不会跳。展开时顶栏直接消失，不带动画。
    private var iPhoneColumns: Binding<NavigationSplitViewVisibility> {
        $columns.animation(columns == .detailOnly ? nil : .smooth(duration: 0.25))
    }

    private var selectedLocation: Binding<SidebarItem?> {
        Binding(
            get: { model.sidebarSelection },
            // 窄窗口退回文件夹页时，系统会清掉选中项。
            set: { select($0 ?? .allBills) })
    }

    // iPhone 上分栏最多并排两栏，所以文件夹和列表叠在左栏的栈里。
    private var library: some View {
        NavigationStack(path: listPath) {
            FolderList()
                .groupedBackground()
                .navigationDestination(for: SidebarItem.self) {
                    // 搜索时展开 iPhone Duo，系统会在环境传到之前就读这一页，缺了模型会崩溃。
                    BillListScreen(location: $0).groupedBackground().environment(model)
                }
        }
    }

    /// 合上或窗口变窄时，分栏退回一层层推入的栈。
    private var isCollapsed: Bool { sizeClass != .regular }

    /// 账单页是否打开由模型决定。打开失败时不进账单页。
    /// 返回时保存失败，模型保留文档，提示期间停在列表页，取消后回到账单。
    private var openBill: BillDocument? {
        model.selectedBill != nil && model.unsavedSwitch == nil ? model.document : nil
    }

    private var isBillOpen: Bool { openBill != nil }

    /// 左栏的栈最多两层：文件夹页和一个列表页。列表页跟着模型的位置走，模型改名或移动文件夹时栈顶跟着换。
    private var listPath: Binding<[SidebarItem]> {
        Binding(
            get: { isShowingFolders ? [] : [model.sidebarSelection ?? .allBills] },
            set: { path in
                if isCollapsed { model.failedBill = nil }
                isShowingFolders = path.isEmpty
                // 回到文件夹页时清掉位置，新建账单才会落在根目录。
                select(path.last ?? .allBills)
            })
    }

    private func select(_ location: SidebarItem) {
        guard model.sidebarSelection != location else { return }
        model.sidebarSelection = location
        // 每一页的搜索框相互独立，换位置时清空搜索词。
        model.searchText = ""
    }
}

extension View {
    /// 分栏时左栏的列表系统不画底色，账单列表的底色由 `BillListContent` 隐藏，都会露出和编辑区一样的白底。
    /// 指定这一页的底色后，卡片和选中色也由系统画回分组列表的样子。
    fileprivate func groupedBackground() -> some View {
        containerBackground(Color(.systemGroupedBackground), for: .navigation)
    }

    /// 有系统竖栏时，贴着竖栏的一侧不留边距，另一侧留 20pt，和系统的标题、列表卡片对齐。
    func horizontalPadding(beside verticalEdge: HorizontalEdge?, otherwise length: CGFloat = 16) -> some View {
        self
            .padding(.leading, verticalEdge == nil ? length : verticalEdge == .leading ? 0 : 20)
            .padding(.trailing, verticalEdge == nil ? length : verticalEdge == .trailing ? 0 : 20)
    }
}

extension EnvironmentValues {
    /// 列表和账单是否并排显示。每一栏自己读 horizontalSizeClass 都可能拿到 compact，所以从根视图传入。
    @Entry var isSplit = false
}
