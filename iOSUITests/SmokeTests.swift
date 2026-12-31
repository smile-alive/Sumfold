import XCTest
import notify

/// 在模拟器里走一遍主要流程，每一步留截图供人工检查。
/// 每次测试用一个临时账单库，不碰 app 自己的 Documents 和用户选过的文件夹。
final class SmokeTests: XCTestCase {
    /// 启动后新建的代理都指向同一个运行中的 app。
    @MainActor private var app: XCUIApplication { XCUIApplication() }
    private var library: URL!
    private var lockedFolder: URL { library.appending(path: "Locked") }

    @MainActor
    override func setUp() async throws {
        continueAfterFailure = false
        // 模拟器里的 app 和测试进程共用 Mac 的文件系统，app 能直接打开这个目录。真机上两者隔离，打不开。
        #if !targetEnvironment(simulator)
            throw XCTSkip("The fixture library only works on a simulator.")
        #endif
        library = FileManager.default.temporaryDirectory.appending(path: "SumfoldUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lockedFolder, withIntermediateDirectories: true)
        try Data("# Locked Bill\n1".utf8).write(to: lockedFolder.appending(path: "Locked Bill.sumfold"))
        try Data("# Notes\n1".utf8).write(to: library.appending(path: "Notes.sumfold"))
        // 文件夹只读时保存一定失败，用来检查保存失败时的导航。
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedFolder.path)

        let app = XCUIApplication()
        // 固定英文界面，查询控件时才能按英文标签匹配。
        app.launchArguments = [
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-LibraryRootPath", library.path,
        ]
        app.launch()
    }

    override func tearDown() async throws {
        guard library != nil else { return }
        // 只读文件夹要先恢复权限才能删，测试里可能给它改过名。
        for name in try FileManager.default.contentsOfDirectory(atPath: library.path) where name.contains("Locked") {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: library.appending(path: name).path)
        }
        try FileManager.default.removeItem(at: library)
    }

    @MainActor
    func testCreateEditBrowseAndDeleteBill() throws {
        snapshot("1-folders")
        app.buttons["Settings"].firstMatch.tap()
        snapshot("1a-settings")
        app.buttons["Exchange Rates"].tap()
        snapshot("1b-rates")
        app.navigationBars["Exchange Rates"].buttons.firstMatch.tap()
        app.buttons["Done"].tap()

        app.buttons["New Bill"].firstMatch.tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        dismissKeyboardOnboarding()
        XCTAssertTrue(app.buttons["Sum"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New Bill"].waitForNonExistence(timeout: 5))
        let title = "Smoke \(UUID().uuidString.prefix(6))"
        editor.typeText("# \(title)\n$5")
        // 输入的文字比点击栏里的键处理得晚。先等文字出现，否则符号会插到文字前面。
        let typed = expectation(for: NSPredicate(format: "value == %@", "# \(title)\n$5"), evaluatedWith: editor)
        wait(for: [typed], timeout: 5)
        app.buttons["×"].tap()
        editor.typeText("2")
        app.buttons["+"].tap()
        editor.typeText("$3")
        app.buttons["Comment"].tap()
        editor.typeText("lunch\n")
        app.buttons["Parentheses"].tap()
        app.buttons["Currency"].tap()
        snapshot("2b-currencies")
        app.buttons["Edit Toolbar Currencies"].tap()
        let picker = app.navigationBars["Toolbar Currencies"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the edit key should open the currency list")
        picker.buttons["Done"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        // 关掉弹窗后还在编辑，币种层也还在。
        app.buttons["US Dollar"].tap()
        editor.typeText("1")
        // 括号里已有内容，再按一次括号键跳到 `)` 后面。
        app.buttons["Parentheses"].tap()
        app.buttons["Convert"].tap()
        snapshot("2a-scrolled-bar")
        editor.typeText("USD")
        XCTAssertEqual(editor.value as? String, "# \(title)\n$5 × 2 + $3 // lunch\n($1) in USD")
        snapshot("2-editing")

        app.buttons["Done"].tap()
        // 合计只在退出编辑后显示。
        XCTAssertTrue(element(containing: "14.00 USD").waitForExistence(timeout: 5), "the total should update")
        XCTAssertTrue(app.buttons["New Bill"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sum"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Currency"].waitForNonExistence(timeout: 5))
        snapshot("3-editor")
        app.buttons["Share…"].firstMatch.tap()
        // 分享面板在系统进程里，按系统语言显示，只能按标识查找。
        let shareSheet = app.descendants(matching: .any)["ShareSheet.RemoteContainerView"].firstMatch
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 5), "sharing should open the share sheet")
        snapshot("3a-share")
        // 点面板外的空白处关闭。
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        XCTAssertTrue(shareSheet.waitForNonExistence(timeout: 5), "the share sheet should close")
        app.buttons["More"].tap()
        snapshot("4-editor-menu")
        app.buttons["Format Bill"].tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["All Bills"].tap()
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the new bill should be listed")
        snapshot("5-list")

        app.buttons["View Options"].tap()
        snapshot("6-list-menu")
        app.buttons["View as Gallery"].tap()
        snapshot("7-gallery")
        app.buttons["View Options"].tap()
        app.buttons["View as List"].tap()

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText(title)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "search should find the new bill")
        snapshot("7a-search")
        app.buttons["close"].firstMatch.tap()

        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "a deleted bill should leave the list")
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 2), "deleting a bill should offer undo")
        snapshot("8-undo-bar")
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "undo should bring the bill back")

        // 账单页里删除同样不弹确认，回到列表后可以撤销。
        row.tap()
        app.buttons["More"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 4), "deleting from the bill should offer undo")
        XCTAssertFalse(app.alerts.firstMatch.exists, "deleting a bill should not ask for confirmation")
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "undo should bring the bill back")
    }

    /// 返回时保存失败，要留在账单页并提示，不能丢掉修改。
    @MainActor
    func testStaysOnTheBillWhenSavingFails() throws {
        app.buttons["Locked"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Locked Bill")).firstMatch.tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        dismissKeyboardOnboarding()
        editor.typeText("9")
        // 自动保存失败的提示可能先弹出。
        let autosaveError = app.alerts["Couldn't Save the Bill"]
        if autosaveError.waitForExistence(timeout: 3) { autosaveError.buttons["OK"].tap() }

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let unsaved = app.alerts["Your latest changes to this bill couldn't be saved."]
        XCTAssertTrue(unsaved.waitForExistence(timeout: 5), "leaving should report the failed save")
        snapshot("9-save-failed")
        unsaved.buttons["Cancel"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 2), "the bill should stay open")
        XCTAssertTrue((editor.value as? String)?.contains("9") == true, "the edit should be kept")
        snapshot("9a-still-editing")
    }

    /// 后台期间的外部改动在回到前台时出现；根目录被移走后，打开的账单仍保存到新位置。
    @MainActor
    func testFollowsExternalChanges() throws {
        app.buttons["All Bills"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Notes")).firstMatch.tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        dismissKeyboardOnboarding()
        editor.typeText("5")

        // 不等自动保存的半秒，马上退到后台，修改也要写到盘上。
        XCUIDevice.shared.press(.home)
        let savedInBackground = expectation(description: "the edit is saved in the background")
        DispatchQueue.global().async { [library] in
            for _ in 0..<30 where !Self.notes(in: library!).contains("5") { Thread.sleep(forTimeInterval: 0.1) }
            if Self.notes(in: library!).contains("5") { savedInBackground.fulfill() }
        }
        wait(for: [savedInBackground], timeout: 5)
        try Data("# Outside\n2".utf8).write(to: library.appending(path: "Outside.sumfold"))
        app.activate()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "the bill should stay open")
        XCTAssertTrue((editor.value as? String)?.contains("5") == true, "the edit should survive")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let outside = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Outside")).firstMatch
        XCTAssertTrue(outside.waitForExistence(timeout: 5), "a bill added in the background should be listed")
        snapshot("10-after-background")

        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Notes")).firstMatch.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("7")
        let moved = library.deletingLastPathComponent().appending(path: library.lastPathComponent + "-moved")
        try coordinatedMove(library, to: moved)
        library = moved
        // 等 app 收到移动通知并改用新路径。
        Thread.sleep(forTimeInterval: 2)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "saving after the move should succeed")
        snapshot("11-after-move")
        let saved = Self.notes(in: moved)
        XCTAssertTrue(
            saved.contains("5") && saved.contains("7"), "the edits should be saved at the new path: \(saved)")
    }

    /// 停在文件夹页时，页面随模型里的位置更新。改名后显示新名字，文件夹被外部删掉后退回根页。
    @MainActor
    func testFolderPageFollowsRenameAndRemoval() throws {
        app.buttons["Locked"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Locked"].waitForExistence(timeout: 5))
        app.buttons["View Options"].tap()
        app.buttons["Rename…"].tap()
        let name = app.alerts["Rename"].textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Locked", "the current name should be filled in")
        name.typeText(" 2")
        app.alerts["Rename"].buttons["Rename"].tap()
        XCTAssertTrue(app.navigationBars["Locked 2"].waitForExistence(timeout: 5), "the page should show the new name")
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Locked Bill")).firstMatch
        row.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the bill should still be listed after going back")
        snapshot("12-after-rename")

        // 改成隐藏名，对 app 来说等于被删掉，tearDown 仍能随整个库一起清理。
        try coordinatedMove(library.appending(path: "Locked 2"), to: library.appending(path: ".Locked"))
        XCTAssertTrue(app.buttons["All Bills"].waitForExistence(timeout: 10), "a removed folder should close its page")
        XCTAssertFalse(app.navigationBars["Locked 2"].exists)
        snapshot("13-after-removal")
    }

    @MainActor
    func testUndoBarFollowsBackToTheFolderPage() throws {
        let (file, row) = try openFolderWithBill()
        delete(row)
        goBackToFolders()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 1), "the folder page should still offer undo")
        snapshot("14-undo-on-folders")
        undo.tap()
        // 资料库在容器外，撤销没生效的话，到时删除会失败并弹窗。
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 6), "the undone bill should not be trashed")
        app.buttons["Trips"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "undo should bring the bill back")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// 列表页平时没有第一响应者，摇一摇撤销靠撤销条里的隐形视图。
    @MainActor
    func testShakeUndoesDeletionOnTheList() throws {
        let (_, row) = try openFolderWithBill()
        delete(row)
        shakeAndUndo()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "shake to undo should bring the bill back")
    }

    @MainActor
    func testShakeUndoesDeletionOnTheFolderPage() throws {
        let (_, row) = try openFolderWithBill()
        delete(row)
        goBackToFolders()
        shakeAndUndo(waiting: 6)
        // 资料库在容器外，撤销没生效的话，到时删除会失败并弹窗。
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 6), "the undone bill should not be trashed")
        app.buttons["Trips"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "shake to undo should bring the bill back")
    }

    /// 只读的 Locked 删不掉账单，另建一个可写的文件夹并进入。
    @MainActor
    private func openFolderWithBill() throws -> (file: URL, row: XCUIElement) {
        let folder = library.appending(path: "Trips")
        let file = folder.appending(path: "Trip.sumfold")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# Trip\n1".utf8).write(to: file)
        let link = app.buttons["Trips"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10), "a new folder should be listed")
        link.tap()
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Trip")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        return (file, row)
    }

    @MainActor
    private func delete(_ row: XCUIElement) {
        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 2), "a deleted bill should leave the list")
    }

    @MainActor
    private func goBackToFolders() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Trips"].waitForNonExistence(timeout: 2))
    }

    /// 模拟器没有摇动接口，用它内部的 Darwin 通知触发。
    @MainActor
    private func shakeAndUndo(waiting seconds: TimeInterval = 0) {
        notify_post("com.apple.UIKit.SimulatorShake")
        // 按标题找：到时后删除失败的弹窗也是 alert。
        let alert = app.alerts["Undo Delete"]
        XCTAssertTrue(alert.waitForExistence(timeout: 2), "shaking should offer to undo")
        snapshot("15-shake")
        // 超过 5 秒的撤销时限再点，仍要能恢复。
        Thread.sleep(forTimeInterval: seconds)
        alert.buttons["Undo"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 2))
        // 全新的模拟器第一次撤销时，系统会先弹教学页，关掉后才执行撤销。
        let tutorial = app.staticTexts["Double-tap with three fingers."]
        if tutorial.waitForExistence(timeout: 1) {
            snapshot("16-undo-tutorial")
            Thread.sleep(forTimeInterval: seconds)
            app.buttons["OK"].tap()
        }
    }

    /// 点击把光标放在行首，输入会改掉标题，文件随之改名，所以按内容找。
    private static func notes(in library: URL) -> String {
        let bills = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)) ?? []
        return bills.filter { $0.pathExtension == "sumfold" }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .first { $0.contains("Notes") } ?? ""
    }

    private func coordinatedMove(_ source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: (any Error)?
        coordinator.coordinate(
            writingItemAt: source, options: .forMoving, writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    /// 新模拟器第一次弹出键盘时，系统会先介绍滑行输入。
    @MainActor
    private func dismissKeyboardOnboarding() {
        let next = app.buttons["Continue"]
        if next.waitForExistence(timeout: 2) { next.tap() }
    }

    @MainActor
    private func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
