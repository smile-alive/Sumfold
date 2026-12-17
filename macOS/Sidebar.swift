import SumfoldLibrary
import SwiftUI

struct Sidebar: View {
    /// 窗口控件和侧栏按钮约占 186 pt。宽度不足时，工具栏会反复切换溢出状态。
    static let minWidth: CGFloat = 200

    @Environment(LibraryModel.self) private var model
    @Environment(\.appearsActive) private var appearsActive
    /// SwiftUI 收起侧栏时不会自动隐藏工具栏按钮。
    let newFolderScale: CGFloat
    let isNewFolderHidden: Bool

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section {
                Label("All Bills", systemImage: "folder")
                    .badge(model.allBills.count)
                    .tag(SidebarItem.allBills)
            }
            if let folders = model.tree?.folders, !folders.isEmpty {
                Section("Folders") {
                    OutlineGroup(folders, children: \.subfolders) { row($0) }
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button("New Folder", systemImage: "folder.badge.plus") { model.newFolder() }
                    .help("New Folder")
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 15))
                    // 自绘按钮不会跟系统工具栏一样在窗口失焦时变灰。
                    .foregroundStyle(appearsActive ? .primary : .tertiary)
                    // 与工具栏里边栏按钮的玻璃圆底同尺寸。
                    .frame(width: 36, height: 36)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .scaleEffect(newFolderScale)
                    .opacity(newFolderScale)
            }
            // 工具栏共享的玻璃底不随 scaleEffect 缩放，改由按钮自己画。
            .sharedBackgroundVisibility(.hidden)
            .hidden(isNewFolderHidden)
        }
        .focusedValue(\.libraryItem, model.selectedFolder.map(LibraryItem.folder))
    }

    private func row(_ folder: Folder) -> some View {
        Label(folder.name, systemImage: "folder")
            .badge(folder.bills.count)
            .tag(SidebarItem.folder(folder.url))
            .contextMenu { FolderMenu(folder: folder.url) }
    }
}

extension Folder {
    /// OutlineGroup 用 nil 区分叶节点和空文件夹。
    fileprivate var subfolders: [Folder]? { folders.isEmpty ? nil : folders }
}

struct FolderMenu: View {
    @Environment(LibraryModel.self) private var model
    let folder: URL

    var body: some View {
        Button("New Bill") { model.newBill(in: folder) }
        Button("New Folder…") { model.newFolder(in: folder) }
        Divider()
        ItemActions(model: model, item: .folder(folder))
    }
}
