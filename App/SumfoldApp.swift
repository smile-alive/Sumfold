import SwiftUI

@main
struct SumfoldApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @AppStorage(AppDelegate.showsStatusItemKey) private var showsStatusItem = AppDelegate.showsStatusItemDefault

    var body: some Scene {
        let library = appDelegate.library
        Window("Sumfold", id: "main") {
            ContentView()
                .environment(library)
                .modifier(SceneActionsBridge(delegate: appDelegate))
        }
        .defaultSize(width: 1280, height: 800)
        // 每次启动都显示主窗口。状态栏图标要靠主窗口根视图交出的 openWindow 和 openSettings 才能打开窗口。
        .defaultLaunchBehavior(.presented)
        .onChange(of: showsStatusItem, initial: true) { appDelegate.setStatusItemVisible(showsStatusItem) }
        .commands {
            LibraryCommands(library: library, showMainWindow: appDelegate.showMainWindow)
            CommandGroup(after: .pasteboard) {
                Button("Copy Line Result") {
                    NSApp.sendAction(#selector(EditorTextView.copyLineResult(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(library.document == nil)
            }
            // ⌘F 留给编辑区的查找栏，搜索全部账单用备忘录的 ⌥⌘F。
            CommandGroup(after: .textEditing) {
                Button("Search") {
                    appDelegate.showMainWindow()
                    library.isSearchFocusRequested = true
                }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(library.tree == nil)
            }
            TextEditingCommands()
            SidebarCommands()
        }

        Settings {
            SettingsView()
                .environment(library)
        }
    }
}

/// 「文件」菜单。新建、导入和选择资料库会先打开主窗口。结果和错误弹窗都只在主窗口里显示，窗口关着时
/// 命令会在后台执行，用户看不到反馈。
private struct LibraryCommands: Commands {
    let library: LibraryModel
    let showMainWindow: () -> Void
    @FocusedValue(\.libraryItem) private var item

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Bill") {
                showMainWindow()
                library.newBill()
            }
            .keyboardShortcut("n")
            .disabled(library.tree == nil)
            Button("New Folder") {
                showMainWindow()
                library.newFolder()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(library.tree == nil)
            Divider()
            Button("Rename…") {
                if let folder = item?.folder { library.beginRename(folder) }
            }
            .disabled(item?.folder == nil)
            if let item {
                MoveToMenu(model: library, item: item.url)
            } else {
                // 空的 Menu 加 .disabled 在菜单栏里仍显示为可用的空子菜单，所以用按钮占位。
                Button("Move To") {}
                    .disabled(true)
            }
            Divider()
            Button("Import…") {
                showMainWindow()
                library.importItems()
            }
            .disabled(library.tree == nil)
            Button("Export…") {
                if let item { library.exportItem(item.url) }
            }
            .disabled(item == nil)
            Divider()
            Button("Move to Trash") {
                // 只在侧栏或列表有焦点时可用；万一焦点值没跟上，也不能在打字时把账单移到废纸篓。
                guard let item, !(NSApp.keyWindow?.firstResponder is NSText) else { return }
                library.trash(item.url)
            }
            .keyboardShortcut(.delete)
            .disabled(item == nil)
            Divider()
            Button("Choose Library Folder…") {
                showMainWindow()
                library.isChoosingRoot = true
            }
        }
    }
}

private struct SceneActionsBridge: ViewModifier {
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content
            .onAppear {
                delegate.openMainWindow = { openWindow(id: "main") }
                delegate.openSettingsWindow = { openSettings() }
            }
            .onDisappear { delegate.mainWindowDidClose() }
    }
}
