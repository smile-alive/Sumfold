import SumfoldLibrary
import SwiftUI

/// 打开的账单不带 URL：标题改名会换路径，换值会让导航栈重建编辑器并收起键盘。
enum Route: Hashable {
    case bills(SidebarItem)
    case bill
}

struct RootView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Route] = []

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            FolderList()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .bills(let location): BillListScreen(location: location)
                    case .bill: BillScreen()
                    }
                }
        }
        .onChange(of: isBillOpen, initial: true) { _, isOpen in
            if isOpen, path.last != .bill { path.append(.bill) }
            if !isOpen, path.last == .bill { path.removeLast() }
        }
        .onChange(of: path) { _, path in userDidNavigate(to: path) }
        // 换了账单库，旧库的文件夹页已无意义。
        .onChange(of: model.openCount) { path.removeAll { $0 != .bill } }
        // 根目录被外部移动时，文件夹页跟着换到新路径，与模型里的位置一致。
        .onChange(of: model.root) { old, new in
            guard let old, let new else { return }
            path = path.map { route in
                guard case .bills(.folder(let url)) = route,
                    let path = Library.relocatedPath(url.path, from: old.path, to: new.path)
                else { return route }
                return .bills(.folder(URL(filePath: path)))
            }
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
        .alert(folderNamingTitle, item: $model.folderNaming) { naming in
            TextField("Name", text: $model.folderName)
            switch naming {
            case .create: Button("Create") { model.commitFolderName(naming) }.disabled(!model.canCommitFolderName)
            case .rename: Button("Rename") { model.commitFolderName(naming) }.disabled(!model.canCommitFolderName)
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(model.failure?.title ?? "", item: $model.failure) { _ in
            Button("OK") {}
        } message: { failure in
            Text(failure.message)
        }
        .alert("Your latest changes to this bill couldn't be saved.", item: $model.unsavedSwitch) { unsaved in
            Button("Discard Changes", role: .destructive) { model.discardUnsavedChanges(andOpen: unsaved.target) }
            Button("Cancel", role: .cancel) {}
        } message: { unsaved in
            Text(unsaved.message)
        }
    }

    /// 账单页是否在栈顶由模型决定。打开失败时不进账单页。
    /// 返回时保存失败，模型保留文档，提示期间停在列表页，取消后回到账单。
    /// 在返回动画中途重新推入会留下两层底部工具栏，所以等提示关掉再推入。
    private var isBillOpen: Bool {
        model.document != nil && model.selectedBill != nil && model.unsavedSwitch == nil
    }

    /// 停在列表页时，模型的位置和选中项跟着页面走。推入账单页不用同步。
    private func userDidNavigate(to path: [Route]) {
        guard path.last != .bill else { return }
        // 回到文件夹页时清掉位置，新建账单才会落在根目录。
        let location =
            path.reversed().lazy.compactMap { route -> SidebarItem? in
                if case .bills(let location) = route { return location }
                return nil
            }.first ?? .allBills
        if model.sidebarSelection != location {
            model.sidebarSelection = location
            // 每一页的搜索框各管各的，换页时清空。
            model.searchText = ""
        }
        // 模型关掉文档时由上面的 onChange 移除账单页，这里只处理用户返回。
        if isBillOpen { model.selectedBill = nil }
    }

    private var folderNamingTitle: LocalizedStringKey {
        if case .create = model.folderNaming { "New Folder" } else { "Rename" }
    }
}
