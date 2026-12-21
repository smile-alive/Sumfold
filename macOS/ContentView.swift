import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.appearsActive) private var appearsActive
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
                    Text("Choose a folder to store your bills (.\(Library.billExtension) files).")
                    Text("Store it in iCloud Drive to sync across your devices.")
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
        .onChange(of: appearsActive, initial: true) { _, isActive in
            if isActive { model.ratesModel.refreshIfNeeded() }
        }
        .onDisappear { Task { await model.saveDocument() } }
        .fileImporter(isPresented: $model.isChoosingRoot, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                Task {
                    if let message = await model.chooseRoot(url) {
                        model.failure = Failure(
                            title: String(appLocalized: "Couldn't Open the Folder"), message: message)
                    }
                }
            case .failure(let error):
                model.failure = Failure(
                    title: String(appLocalized: "Couldn't Open the Folder"), message: error.localizedDescription)
            }
        }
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
