import KeyboardShortcuts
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
                .environment(\.locale, AppLanguage.shared.locale)
                .modifier(SceneActionsBridge(delegate: appDelegate))
        }
        .defaultSize(width: 1280, height: 800)
        // 菜单栏依赖主窗口首次出现时提供的窗口操作。
        .defaultLaunchBehavior(.presented)
        .onChange(of: showsStatusItem, initial: true) { appDelegate.setStatusItemVisible(showsStatusItem) }
        .commands {
            LibraryCommands(library: library, showMainWindow: appDelegate.showMainWindow)
            EditorCommands()
            if showsStatusItem {
                CommandGroup(replacing: .appTermination) {
                    Button(String(appLocalized: "Move to Menu Bar")) {
                        Task { await appDelegate.moveToMenuBar() }
                    }
                    .keyboardShortcut("q")
                    Button(String(appLocalized: "Quit Sumfold")) { NSApp.terminate(nil) }
                }
            }
            // Cmd+F 留给编辑器内的查找。
            CommandGroup(after: .textEditing) {
                Button(String(appLocalized: "Search")) {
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
                .environment(\.locale, AppLanguage.shared.locale)
        }
    }
}

/// 只作用于编辑区，焦点不在编辑区时置灰。
private struct EditorCommands: Commands {
    @AppStorage(FormatSettings.shortcutKey) private var formatShortcut: String?
    @FocusedValue(\.isEditingBill) private var isEditingBill

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button(String(appLocalized: "Copy Line Result")) {
                NSApp.sendAction(#selector(EditorTextView.copyLineResult(_:)), to: nil, from: nil)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(isEditingBill != true)
            Button(String(appLocalized: "Format Bill")) {
                NSApp.sendAction(#selector(EditorTextView.formatBill(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(FormatSettings.shortcut(from: formatShortcut)?.toSwiftUI)
            .disabled(isEditingBill != true)
        }
    }
}

/// 新建、导入和选择资料库前先打开主窗口，用户才能看到结果和错误。
private struct LibraryCommands: Commands {
    let library: LibraryModel
    let showMainWindow: () -> Void
    @FocusedValue(\.libraryItem) private var item

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(String(appLocalized: "New Bill")) {
                showMainWindow()
                library.newBill()
            }
            .keyboardShortcut("n")
            .disabled(library.tree == nil)
            Button(String(appLocalized: "New Folder…")) {
                showMainWindow()
                library.newFolder()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(library.tree == nil)
            Divider()
            Button(String(appLocalized: "Rename…")) {
                if let folder = item?.folder { library.beginRename(folder) }
            }
            .disabled(item?.folder == nil)
            if let item {
                MoveToMenu(model: library, item: item.url)
            } else {
                // 菜单栏仍会显示可用的空子菜单，改用禁用的按钮占位。
                Button(String(appLocalized: "Move To")) {}
                    .disabled(true)
            }
            Divider()
            Button(String(appLocalized: "Import…")) {
                showMainWindow()
                library.importItems()
            }
            .disabled(library.tree == nil)
            Button(String(appLocalized: "Export…")) {
                if let item { library.exportItem(item.url) }
            }
            .disabled(item == nil)
            Divider()
            Button(String(appLocalized: "Move to Trash")) {
                // 焦点值可能滞后。编辑文本时不能把账单移到废纸篓。
                guard let item, !(NSApp.keyWindow?.firstResponder is NSText) else { return }
                library.trash(item.url)
            }
            .keyboardShortcut(.delete)
            .disabled(item == nil)
            Divider()
            Button(String(appLocalized: "Choose Library Folder…")) {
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
