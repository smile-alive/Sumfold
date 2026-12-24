import SumfoldLibrary
import SwiftUI

struct BillListScreen: View {
    @Environment(LibraryModel.self) private var model
    let location: SidebarItem

    var body: some View {
        @Bindable var model = model
        BillListContent()
            .navigationTitle(title)
            .committedSearchable(
                $model.searchText, prompt: Text("Search All Bills"), focusRequest: $model.isSearchFocusRequested
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // 省略号留给系统溢出菜单，栏里放不下时会用到它。
                    Menu("View Options", systemImage: "line.3.horizontal.decrease") {
                        ViewOptionsMenu(model: model)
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
        return model.folderName(url)
    }
}
