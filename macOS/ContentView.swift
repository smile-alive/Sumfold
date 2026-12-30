import SumfoldCore
import SumfoldLibrary
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.appearsActive) private var appearsActive
    @FocusState private var isSearchFocused: Bool
    @AppStorage(BillViewMode.storageKey) private var viewMode = BillViewMode.list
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
                    Text("Choose a folder to store your bills (.\(Library.billExtension) files).")
                    Text("Store it in iCloud Drive to sync across your devices.")
                } actions: {
                    chooseFolderButton
                }
            } else if model.tree == nil, model.document == nil, let error = model.scanError {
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
        .onChange(of: appearsActive, initial: true) { _, isActive in
            if isActive { model.ratesModel.refreshIfNeeded() }
        }
        .onDisappear { Task { await model.saveDocument() } }
        .fileImporter(isPresented: $model.isChoosingRoot, allowedContentTypes: [.folder]) { result in
            Task {
                do {
                    try await model.chooseRoot(try result.get())
                } catch {
                    // 有没存的修改说明卡在保存上，让用户可以放弃修改后再选一次。
                    if model.document?.hasUnsavedEdits == true {
                        model.unsavedSwitch = UnsavedSwitch(target: nil, message: LibraryModel.message(for: error))
                    } else {
                        model.fail(String(appLocalized: "Couldn't Open the Folder"), error)
                    }
                }
            }
        }
        .libraryAlerts()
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

    private var chooseFolderButton: some View {
        Button("Choose Folder…") { model.isChoosingRoot = true }
            .buttonStyle(.borderedProminent)
    }
}
