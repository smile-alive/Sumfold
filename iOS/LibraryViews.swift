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
                .listRowBackground(Color(.secondarySystemGroupedBackground))
            }
            Section {
                NavigationLink(value: SidebarItem.allBills) {
                    Label("All Bills", systemImage: "folder")
                        .badge(model.allBills.count)
                }
            }
            .listRowBackground(Color(.secondarySystemGroupedBackground))
            if let folders = model.tree?.folders, !folders.isEmpty {
                Section("Folders") {
                    OutlineGroup(folders, children: \.subfolders) { folder in
                        NavigationLink(value: SidebarItem.folder(folder.url)) {
                            Label(folder.name, systemImage: "folder")
                                .badge(folder.bills.count)
                        }
                        .contextMenu { FolderMenu(folder: folder.url) { folderToDelete = folder } }
                        .swipeActions {
                            // 不设 destructive。否则滑动后系统先把行收起，确认前看起来已经删掉了。
                            Button("Delete", systemImage: "trash") { folderToDelete = folder }
                                .tint(.red)
                        }
                    }
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))
            }
        }
        .listStyle(.insetGrouped)
        // confirmationDialog 在 iPhone 上会画成盖住列表的气泡，这里用居中弹窗。
        .alert("Delete \"\(folderToDelete?.name ?? "")\" and its bills?", item: $folderToDelete) { folder in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { model.trash(folder.url) }
        }
    }
}

extension Folder {
    /// OutlineGroup 用 nil 区分叶节点和空文件夹。
    fileprivate var subfolders: [Folder]? { folders.isEmpty ? nil : folders }
}
