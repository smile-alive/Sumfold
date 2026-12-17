import AppKit
import SumfoldLibrary

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    static let showsStatusItemKey = "ShowsMenuBarIcon"
    static let showsStatusItemDefault = true

    let library = LibraryModel()
    // 主窗口关闭后，菜单栏仍需调用 SwiftUI 提供的窗口操作。
    var openMainWindow: (() -> Void)?
    var openSettingsWindow: (() -> Void)?
    private var statusItem: NSStatusItem?

    private lazy var statusMenu: NSMenu = {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(item(String(localized: "Open Sumfold"), #selector(showMainWindow)))
        menu.addItem(item(String(localized: "New Bill"), #selector(newBill)))
        menu.addItem(item(String(localized: "Settings…"), #selector(showSettings)))
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: String(localized: "Quit Sumfold"), action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: ""))
        return menu
    }()

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = Theme.saved.appearance
    }

    // 最后关闭的可能是设置窗口。只有主窗口关闭时才判断是否退出。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func mainWindowDidClose() {
        guard WindowClosing.quitsApp(closingMainWindow: true, showsStatusItem: statusItem != nil) else { return }
        // 等主窗口关闭后再退出。
        Task { NSApp.terminate(nil) }
    }

    /// 保存在主 actor 之外进行，先回复稍后退出，存完再答复。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            let saved = await library.saveDocument()
            sender.reply(toApplicationShouldTerminate: saved || confirmQuitWithoutSaving())
        }
        return .terminateLater
    }

    private func confirmQuitWithoutSaving() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Your latest changes to this bill couldn't be saved.")
        alert.informativeText = library.failure?.message ?? ""
        // 避免主窗口重复报告同一错误。
        library.failure = nil
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Quit Anyway"))
        alert.buttons[1].hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    // isVisible 会另存一份偏好，可能与应用设置冲突。
    func setStatusItemVisible(_ visible: Bool) {
        if visible, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "sum", accessibilityDescription: "Sumfold")
            item.button?.target = self
            item.button?.action = #selector(statusItemClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            statusItem = item
        } else if !visible, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func statusItemClicked() {
        // 辅助功能的 AXPress 没有 currentEvent，按左键处理。
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            // 常驻菜单会接管左键点击。
            statusItem?.menu = statusMenu
            statusItem?.button?.performClick(nil)
        } else {
            showMainWindow()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(newBill) ? library.tree != nil : true
    }

    @objc func showMainWindow() {
        NSApp.activate()
        openMainWindow?()
    }

    @objc private func newBill() {
        library.newBill()
        showMainWindow()
    }

    @objc private func showSettings() {
        NSApp.activate()
        openSettingsWindow?()
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }
}
