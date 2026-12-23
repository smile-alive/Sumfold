import KeyboardShortcuts
import SumfoldEngine
import SumfoldLibrary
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
            EditorCommands(library: library)
            FontSizeCommands()
            // 同一位置后声明的排在前面。
            CommandGroup(before: .toolbar) {
                ViewOptionsMenu(model: library)
                    .disabled(library.tree == nil)
                Divider()
            }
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

private struct EditorCommands: Commands {
    let library: LibraryModel
    private var shortcuts = ShortcutStore.shared
    @FocusedValue(\.isEditingBill) private var isEditingBill

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button(AppShortcut.copyLineResult.title) {
                NSApp.sendAction(#selector(EditorTextView.copyLineResult(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(shortcuts.swiftUIShortcut(for: .copyLineResult))
            .disabled(isEditingBill != true)
            Button(AppShortcut.copyTotal.title) {
                if let total = library.document?.evaluation.total.fileTotal {
                    library.copy(total.result(precision: library.precision))
                }
            }
            .keyboardShortcut(shortcuts.swiftUIShortcut(for: .copyTotal))
            .disabled(library.document?.evaluation.total.fileTotal == nil)
            Divider()
            Button(AppShortcut.formatBill.title) {
                NSApp.sendAction(#selector(EditorTextView.formatBill(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(shortcuts.swiftUIShortcut(for: .formatBill))
            .disabled(isEditingBill != true)
            Button(AppShortcut.toggleComment.title) {
                NSApp.sendAction(#selector(EditorTextView.toggleComment(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(shortcuts.swiftUIShortcut(for: .toggleComment))
            .disabled(isEditingBill != true)
            Button(AppShortcut.toggleHeader.title) {
                NSApp.sendAction(#selector(EditorTextView.toggleHeader(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(shortcuts.swiftUIShortcut(for: .toggleHeader))
            .disabled(isEditingBill != true)
            Button(AppShortcut.insertSum.title) {
                NSApp.sendAction(#selector(EditorTextView.insertSum(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(shortcuts.swiftUIShortcut(for: .insertSum))
            .disabled(isEditingBill != true)
        }
    }
}

private struct FontSizeCommands: Commands {
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultPoints

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button(String(appLocalized: "Increase Font Size")) {
                fontSize = EditorFontSize.increased(from: fontSize)
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(fontSize >= EditorFontSize.range.upperBound)
            Button(String(appLocalized: "Decrease Font Size")) {
                fontSize = EditorFontSize.decreased(from: fontSize)
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(fontSize <= EditorFontSize.range.lowerBound)
            Button(String(appLocalized: "Reset Font Size")) {
                fontSize = EditorFontSize.defaultPoints
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(fontSize == EditorFontSize.defaultPoints)
            Divider()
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
                MoveToMenu(model: library, item: item.url, isInMenuBar: true)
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
            ShareButton(model: library, bill: library.document?.url)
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
