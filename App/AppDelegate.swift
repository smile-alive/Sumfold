import AppKit
import SumfoldLibrary

/// 持有资料库，退出时才能保存打开的账单，保存失败时中止退出。
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    static let showsStatusItemKey = "ShowsMenuBarIcon"
    static let showsStatusItemDefault = true

    let library = LibraryModel()
    // SwiftUI 只在视图里提供 openWindow / openSettings，由主窗口根视图出现时交过来；窗口关闭后仍可调用。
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

    // 只有一个 Window 场景时 SwiftUI 默认在最后一个窗口关闭后退出。这里不按「最后一个窗口」判断：最后关掉的
    // 可能是设置窗口，关设置窗口不该退出。是否退出只看主窗口，见 mainWindowDidClose。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// 规则见 `WindowClosing`。保存和保存失败的确认由 applicationShouldTerminate 负责。
    func mainWindowDidClose() {
        guard WindowClosing.quitsApp(closingMainWindow: true, showsStatusItem: statusItem != nil) else { return }
        // 等这次关窗口走完再退出。
        Task { NSApp.terminate(nil) }
    }

    /// 编辑写不进文件（例如文件被锁）时直接退出会丢内容，交给用户决定。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !library.saveDocument() else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "Your latest changes to this bill couldn't be saved.")
        alert.informativeText = library.errorMessage ?? ""
        // 清掉，免得窗口自己的错误弹窗在这个之后重复同一条信息。
        library.errorMessage = nil
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Quit Anyway"))
        alert.buttons[1].hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    // MARK: Status item

    // 按设置创建或移除，不用 isVisible：它会把可见性另写一份进偏好，和设置项分叉。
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
            // 只在右键时挂上菜单：挂着菜单的状态栏按钮左键也只会弹菜单。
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
