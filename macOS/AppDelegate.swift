import AppKit
import KeyboardShortcuts
import SumfoldLibrary

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    static let showsStatusItemKey = "ShowsMenuBarIcon"
    static let showsStatusItemDefault = true

    let library = LibraryModel()
    // 主窗口关闭后，菜单栏仍需调用 SwiftUI 提供的窗口操作。
    var openMainWindow: (() -> Void)?
    var openSettingsWindow: (() -> Void)?
    private var statusItem: NSStatusItem?

    private var statusMenu: NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(item(String(appLocalized: "Open Sumfold"), #selector(showMainWindow)))
        menu.addItem(item(String(appLocalized: "New Bill"), #selector(newBill)))
        menu.addItem(item(String(appLocalized: "Settings…"), #selector(showSettings)))
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: String(appLocalized: "Quit Sumfold"), action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: ""))
        return menu
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = Theme.saved.appearance
        KeyboardShortcuts.onKeyUp(for: .toggleApp) { [weak self] in
            self?.toggleAppVisibility()
        }
    }

    // 最后关闭的可能是设置窗口。是否退出由 mainWindowDidClose 判断，这里只在菜单栏图标还在时收起 Dock 图标。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        if statusItem != nil { Task { await moveToMenuBar(closingWindows: false) } }
        return false
    }

    func mainWindowDidClose() {
        guard WindowClosing.quitsApp(closingMainWindow: true, showsStatusItem: statusItem != nil) else { return }
        // 等主窗口关闭后再退出。不能放进 Task：terminate 会占着主队列等保存，保存却要排在它后面，app 会卡死。
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    // 只处理应用内的快捷键和关窗。系统关机、注销和显式退出仍走正常的终止流程。
    func moveToMenuBar(closingWindows: Bool = true) async {
        guard await library.saveDocument() else {
            showMainWindow()
            return
        }
        guard statusItem != nil, NSApp.modalWindow == nil else { return }
        if closingWindows {
            guard openWindows.allSatisfy({ $0.attachedSheet == nil }) else { return }
            for window in openWindows { window.performClose(nil) }
        }
        // 保存期间用户可能又打开了窗口。
        guard openWindows.isEmpty else { return }
        NSApp.setActivationPolicy(.accessory)
    }

    private var openWindows: [NSWindow] {
        NSApp.windows.filter { $0.styleMask.contains(.closable) && ($0.isVisible || $0.isMiniaturized) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard sender.activationPolicy() == .accessory else { return true }
        showMainWindow()
        return false
    }

    /// 保存在主 actor 之外进行，先回复稍后退出，存完再答复。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            // 直接保存文档，不用 saveDocument：它会让主窗口重复报告同一错误。
            do {
                try await library.document?.save()
                sender.reply(toApplicationShouldTerminate: true)
            } catch {
                sender.reply(toApplicationShouldTerminate: confirmQuitWithoutSaving(error))
            }
        }
        return .terminateLater
    }

    private func confirmQuitWithoutSaving(_ error: any Error) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(appLocalized: "Your latest changes to this bill couldn't be saved.")
        alert.informativeText = LibraryModel.message(for: error)
        alert.addButton(withTitle: String(appLocalized: "Cancel"))
        alert.addButton(withTitle: String(appLocalized: "Quit Anyway"))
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
            restoreDockIcon()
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

    private func restoreDockIcon() {
        if NSApp.activationPolicy() == .accessory {
            NSApp.setActivationPolicy(.regular)
        }
    }

    @objc func showMainWindow() {
        restoreDockIcon()
        openMainWindow?()
        activateAfterOpeningWindow()
    }

    private func toggleAppVisibility() {
        let hasVisibleWindow = NSApp.windows.contains {
            $0.styleMask.contains(.closable) && $0.isVisible && !$0.isMiniaturized
        }
        if NSApp.isActive, hasVisibleWindow {
            NSApp.hide(nil)
        } else {
            showMainWindow()
        }
    }

    @objc private func newBill() {
        library.newBill()
        showMainWindow()
    }

    @objc private func showSettings() {
        restoreDockIcon()
        openSettingsWindow?()
        activateAfterOpeningWindow()
    }

    private func activateAfterOpeningWindow() {
        // 状态栏点击不会自动激活应用，协作式 NSApp.activate() 在其他应用处于前台时会被忽略。
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            await Task.yield()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }
}
