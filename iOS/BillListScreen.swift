import SumfoldLibrary
import SwiftUI

struct BillListScreen: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage(BillViewMode.storageKey) private var viewMode = BillViewMode.list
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
        guard case .folder(let url) = location else { return String(appLocalized: "All Bills") }
        return model.folder(at: url)?.name ?? url.lastPathComponent
    }
}
