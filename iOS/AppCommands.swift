import SumfoldEngine
import SumfoldLibrary
import SwiftUI

/// iPad 菜单栏和外接键盘的命令，除了搜索，快捷键和 Mac 的默认值一致。
struct AppCommands: Commands {
    let library: LibraryModel
    @FocusedValue(EditorController.self) private var editor

    var body: some Commands {
        // 设置和命名弹窗打开时，菜单栏仍然能点。
        let isUnavailable = library.tree == nil || library.isShowingSettings || library.folderNaming != nil
        CommandGroup(replacing: .appSettings) {
            Button(String(appLocalized: "Settings…"), systemImage: "gearshape") { library.isShowingSettings = true }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button(String(appLocalized: "New Bill"), systemImage: "square.and.pencil") { library.newBill() }
                .keyboardShortcut("n")
                .disabled(isUnavailable)
            Button(String(appLocalized: "New Folder…"), systemImage: "folder.badge.plus") { library.newFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(isUnavailable)
            // 作用于打开的账单。
            let document = isUnavailable || library.selectedBill == nil ? nil : library.document
            Divider()
            if let document {
                MoveToMenu(model: library, item: document.url, isInMenuBar: true)
            } else {
                Button(String(appLocalized: "Move To"), systemImage: "folder") {}
                    .disabled(true)
            }
            // iPadOS 菜单栏里的 ShareLink 点了没有反应，所以自己弹分享面板。
            Button(String(appLocalized: "Share"), systemImage: "square.and.arrow.up") {
                if let document { editor?.share(library.share(of: document.url), title: document.displayTitle) }
            }
            .disabled(document == nil || editor == nil)
            Divider()
            // 不设快捷键：编辑时 Cmd+Delete 是删到行首。
            Button(String(appLocalized: "Delete"), systemImage: "trash", role: .destructive) {
                if let document { library.trashBill(document.url, title: document.displayTitle) }
            }
            .disabled(document == nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(
                String(appLocalized: "Copy Line Result"), systemImage: "text.line.first.and.arrowtriangle.forward"
            ) {
                if let result = editor?.editingLineResult { library.copy(result) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(editor?.editingLineResult == nil)
            Button(String(appLocalized: "Copy Total"), systemImage: "doc.on.doc") {
                if let total = library.document?.evaluation.total.fileTotal {
                    library.copy(total.result(precision: library.precision))
                }
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(library.document?.evaluation.total.fileTotal == nil)
            Divider()
            Button(String(appLocalized: "Format Bill"), systemImage: "text.alignleft") { editor?.formatBill() }
                .keyboardShortcut("i", modifiers: .control)
                .disabled(editor == nil)
        }
        // iPhone 没有菜单栏，每一页又各有一个搜索框，所以不提供。
        if UIDevice.isPad {
            // Mac 用的 Option+Cmd+F 在 iPadOS 上是系统的「查找与替换」，重复的命令会被系统丢掉。
            CommandGroup(after: .textEditing) {
                Button(String(appLocalized: "Search"), systemImage: "magnifyingglass") {
                    library.isSearchFocusRequested = true
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(isUnavailable)
            }
        }
        FontSizeCommands()
        // 同一位置后声明的排在前面。
        CommandGroup(before: .toolbar) {
            ViewOptionsMenu(model: library)
                .disabled(library.tree == nil)
            Divider()
        }
        SidebarCommands()
    }
}
