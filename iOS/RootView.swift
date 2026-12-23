import SwiftUI

struct RootView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// 只在分栏外读：分栏里每一栏都可能拿到 compact。
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var isFullScreen = false
    @State private var foldMidX: CGFloat?
    @State private var editingHandoff = EditingHandoff()
    @State private var width: CGFloat = 0
    @State private var isShowingFolders = true

    var body: some View {
        @Bindable var model = model
        Group {
            if isCollapsed { splitView } else { wideView }
        }
        .environment(\.showsBillSelection, !isCollapsed)
        .environment(\.editingHandoff, editingHandoff)
        .onChange(of: isBillOpen, initial: true) { _, isOpen in
            if !isOpen {
                // 全屏只对当前账单有效，下一张账单从两栏开始。
                isFullScreen = false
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

    private var splitView: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            library
        } detail: {
            if isBillOpen {
                BillScreen(fullScreen: nil)
            }
        }
    }

    /// 宽屏不用 NavigationSplitView：它的左栏不能铺满整屏，开关账单只能整个换视图，没有过渡。
    private var wideView: some View {
        // 和系统分栏的左栏同宽；半折时也照系统分栏，两栏等宽、分界落在折痕上。
        let sidebarWidth = foldMidX ?? min(320, width * 3 / 8)
        return HStack(spacing: 0) {
            library
                .environment(\.isWideLibrary, true)
                .frame(width: isBillOpen ? sidebarWidth : nil)
                .accessibilityHidden(isFullScreen)
            if isBillOpen {
                NavigationStack {
                    BillScreen(fullScreen: $isFullScreen)
                }
                .transition(.move(edge: .trailing))
            }
        }
        .padding(.leading, isFullScreen ? -sidebarWidth : 0)
        .animation(reduceMotion ? nil : .smooth, value: isBillOpen)
        .animation(reduceMotion ? nil : .smooth, value: foldMidX)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .onGeometryChange(for: CGFloat?.self) { proxy in
            // 只看竖向的折痕：横向折痕不切开左右两栏。
            proxy.reservedRegions(kind: .division)
                .first { $0.isActive && $0.frame.height > $0.frame.width }?
                .frame.midX
        } action: {
            foldMidX = $0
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
    /// 宽屏时撤销提示要多让出一段底部距离。
    @Entry var isWideLibrary = false
    @Entry var editingHandoff: EditingHandoff?
}
