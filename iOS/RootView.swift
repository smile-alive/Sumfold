import SwiftUI

struct RootView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// 只在分栏外读：分栏里每一栏都可能拿到 compact。
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var columns = NavigationSplitViewVisibility.doubleColumn
    @State private var isShowingFolders = true

    var body: some View {
        @Bindable var model = model
        Group {
            // 宽屏没打开账单时列表铺满整屏，画廊能按宽度分列、避开折痕；打开账单才分栏。
            if isCollapsed || isBillOpen { splitView } else { library }
        }
        .environment(\.showsBillSelection, !isCollapsed)
        .onChange(of: isBillOpen, initial: true) { _, isOpen in
            if !isOpen {
                // 全屏只对当前账单有效，下一张账单从两栏开始。
                columns = .doubleColumn
                // 宽屏关账单时也要退回列表，否则合上后停在空白的账单页。
                if compactColumn == .detail { compactColumn = .sidebar }
            } else if isCollapsed, compactColumn != .detail {
                compactColumn = .detail
            }
        }
        // 合上变窄时，打开的账单要在栈顶。
        .onChange(of: isCollapsed) { _, isCollapsed in
            if isCollapsed, isBillOpen { compactColumn = .detail }
        }
        // 栈里从账单页返回时关掉账单。分栏时编辑区一直在，不用关。
        .onChange(of: compactColumn) { _, column in
            if isCollapsed, column != .detail, isBillOpen { model.selectedBill = nil }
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
        .sheet(isPresented: $model.isShowingSettings) { SettingsView() }
        .libraryAlerts()
    }

    /// 文件夹页往里推入列表页。铺满整屏和分栏左栏用的是同一个栈，位置存在模型里，切换时不丢。
    private var library: some View {
        NavigationStack(path: listPath) {
            FolderList()
                .libraryPage()
                .navigationDestination(for: SidebarItem.self) { BillListScreen(location: $0).libraryPage() }
        }
    }

    // iPhone 上分栏最多并排两栏，所以文件夹和列表叠在左栏的栈里。
    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            library.environment(\.isSplitSidebar, !isCollapsed)
        } detail: {
            if isBillOpen {
                BillScreen(fullScreen: isCollapsed ? nil : fullScreen)
            }
        }
    }

    /// 合上或分屏变窄时，分栏退回一层层推入的栈。
    private var isCollapsed: Bool { sizeClass != .regular }

    /// 账单页是否打开由模型决定。打开失败时不进账单页。
    /// 返回时保存失败，模型保留文档，提示期间停在列表页，取消后回到账单。
    private var isBillOpen: Bool {
        model.document != nil && model.selectedBill != nil && model.unsavedSwitch == nil
    }

    /// 左栏的栈最多两层：文件夹页和一个列表页。列表页跟着模型的位置走，模型改名或移动文件夹时栈顶跟着换。
    private var listPath: Binding<[SidebarItem]> {
        Binding(
            get: { isShowingFolders ? [] : [model.sidebarSelection ?? .allBills] },
            set: { path in
                isShowingFolders = path.isEmpty
                // 回到文件夹页时清掉位置，新建账单才会落在根目录。
                select(path.last ?? .allBills)
            })
    }

    private var fullScreen: Binding<Bool> {
        Binding(
            get: { columns == .detailOnly },
            set: { columns = $0 ? .detailOnly : .doubleColumn })
    }

    private func select(_ location: SidebarItem) {
        guard model.sidebarSelection != location else { return }
        model.sidebarSelection = location
        // 每一页的搜索框相互独立，换位置时清空搜索词。
        model.searchText = ""
    }
}

extension View {
    fileprivate func libraryPage() -> some View {
        self
            // 全屏键已经能收起左栏，系统的侧栏键是重复的。栈里每一页都要去掉。
            .toolbar(removing: .sidebarToggle)
            // 系统把分栏左栏画成白底灰卡片，和右边的编辑区连成一片。统一成分组列表的灰底白卡片，
            // 铺满整屏时本来就是这样。卡片颜色由各行的 listRowBackground 定。
            .scrollContentBackground(.hidden)
            .containerBackground(Color(.systemGroupedBackground), for: .navigation)
    }
}

extension EnvironmentValues {
    /// 分栏时列表要标出编辑器里打开的是哪张账单，一层层推入时不用。
    @Entry var showsBillSelection = false
    /// 列表是否在两栏的左栏里，撤销提示要多让出一段底部距离。
    @Entry var isSplitSidebar = false
}
