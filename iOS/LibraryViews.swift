import SumfoldLibrary
import SwiftUI

/// iPhone 上点文件夹推入列表页；iPad 上是边栏，点文件夹切换旁边的列表。
struct FolderList: View {
    @Environment(LibraryModel.self) private var model
    @State private var folderToDelete: Folder?
    /// 只有边栏传入。
    var selection: Binding<SidebarItem?>?

    var body: some View {
        if selection != nil {
            page
                .listStyle(.sidebar)
                // 边栏窄，标题和三个按钮挤在一行会被截断。
                .navigationBarTitleDisplayMode(.large)
        } else {
            @Bindable var model = model
            page
                .listStyle(.insetGrouped)
                .committedSearchable($model.searchText, prompt: Text("Search All Bills"))
                .toolbar { LibraryBottomBar(model: model) }
        }
    }

    private var page: some View {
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
            } else if model.isSearching, selection == nil {
                BillListContent()
            } else {
                folders
            }
        }
        .navigationTitle("Folders")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Folder", systemImage: "folder.badge.plus") { model.newFolder() }
                    .disabled(model.tree == nil)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { model.isShowingSettings = true }
            }
        }
    }

    /// 边栏用系统的行背景，才有选中高亮。
    private var rowBackground: Color? {
        selection == nil ? Color(.secondarySystemGroupedBackground) : nil
    }

    private var folders: some View {
        List(selection: selection) {
            if let warning = model.rootWarning {
                Section {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.footnote)
                    Button("Choose Folder in Settings") { model.isShowingSettings = true }
                }
                .listRowBackground(rowBackground)
            }
            Section {
                NavigationLink(value: SidebarItem.allBills) {
                    Label("All Bills", systemImage: "folder")
                        .badge(model.allBills.count)
                }
            }
            .listRowBackground(rowBackground)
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
                .listRowBackground(rowBackground)
            }
        }
        // confirmationDialog 在 iPhone 上会画成盖住列表的气泡，这里用居中弹窗。
        .alert("Delete \"\(folderToDelete?.name ?? "")\" and its bills?", item: $folderToDelete) { folder in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { model.trash(folder.url) }
        }
    }
}
