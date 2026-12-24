import XCTest

/// 拍 README 用的 iPhone 和 iPad 截图，由 `capture.sh` 运行。
final class ScreenshotTests: XCTestCase {
    private struct Language {
        let suffix: String
        let code: String
        let locale: String
        let currency: String
        let allBills: String
        /// 按编辑日期从新到旧，和 `ages` 一一对应。
        let bills: [String]
        /// 只有 iPhone 图里有这一行，用来展示报错。
        let invalidLine: String
        /// 新模拟器第一次弹出键盘时，系统介绍页上的按钮。
        let continueButton: String
    }

    private static let languages = [
        Language(
            suffix: "zh", code: "zh-Hans", locale: "zh_CN", currency: "CNY", allBills: "全部账单",
            bills: ["旅行/东京旅行", "旅行/里斯本周末", "家/12 月开销", "家/存款", "工作/接单报价", "生日礼物"],
            invalidLine: "午饭 €12", continueButton: "继续"),
        Language(
            suffix: "en", code: "en", locale: "en_US", currency: "USD", allBills: "All Bills",
            bills: [
                "Travel/Tokyo Trip", "Travel/Lisbon Weekend", "Home/December Budget", "Home/Savings",
                "Work/Freelance Invoice", "Birthday Gift",
            ],
            invalidLine: "lunch €12", continueButton: "Continue"),
    ]
    /// 账单的编辑日期距今天的天数，让列表里今天、昨天、过去 7 天和过去 30 天各有一组。
    private static let ages = [0, 1, 3, 5, 17, 28]

    @MainActor private var app: XCUIApplication { XCUIApplication() }

    @MainActor
    func testCapture() throws {
        continueAfterFailure = false
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.appearance = .light
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        for language in Self.languages {
            let library = try makeLibrary(for: language, addsInvalidLine: !isPad)
            defer { try? FileManager.default.removeItem(at: library) }
            launch(in: language, library: library)
            if isPad {
                button(language.bills[0]).tap()
                XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
            } else {
                button(language.allBills).tap()
                button(language.bills[1]).tap()
                let editor = app.textViews.firstMatch
                XCTAssertTrue(editor.waitForExistence(timeout: 5))
                // 点正文下方的空白处，光标落在最后一行末尾。`editor.tap()` 会点到标题上。
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
                let next = app.buttons[language.continueButton]
                if next.waitForExistence(timeout: 2) { next.tap() }
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            }
            // 等转场和键盘动画结束，没有可等待的界面元素。
            sleep(2)
            try save(isPad ? "ipad-\(language.suffix)" : "ios-edit-\(language.suffix)", height: isPad ? 900 : 1200)
        }
    }

    /// 模拟器里的 app 和测试进程共用 Mac 的文件系统，app 能直接打开这个目录。
    private func makeLibrary(for language: Language, addsInvalidLine: Bool) throws -> URL {
        let samples = URL(filePath: try environment("SUMFOLD_SAMPLES")).appending(path: language.suffix)
        let library = FileManager.default.temporaryDirectory.appending(path: "Sumfold-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: samples, to: library)
        func file(_ bill: String) -> URL { library.appending(path: "\(bill).sumfold") }

        if addsInvalidLine {
            let bill = file(language.bills[1])
            let text = try String(contentsOf: bill, encoding: .utf8) + language.invalidLine
            try Data(text.utf8).write(to: bill)
        }
        let morning = Calendar.current.startOfDay(for: .now).addingTimeInterval(8.5 * 3600)
        for (bill, age) in zip(language.bills, Self.ages) {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -age, to: morning))
            try FileManager.default.setAttributes(
                [.modificationDate: min(date, .now)], ofItemAtPath: file(bill).path)
        }
        return library
    }

    @MainActor
    private func launch(in language: Language, library: URL) {
        // 从桌面启动，状态栏才不会出现返回上一个 app 的标记。
        XCUIDevice.shared.press(.home)
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(\(language.code))", "-AppleLocale", language.locale,
            "-DisplayCurrency", language.currency, "-LibraryRootPath", library.path, "-HidesRatesBanner", "YES",
        ]
        app.launch()
    }

    /// 按名称找文件夹行或账单行，`name` 可以带文件夹路径。
    @MainActor
    private func button(_ name: String) -> XCUIElement {
        let title = name.split(separator: "/").last.map(String.init) ?? name
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), title)
        return button
    }

    /// 横屏截图的像素是竖的，靠方向标记转正。重画一遍，各种看图软件显示才一致。
    @MainActor
    private func save(_ name: String, height: CGFloat) throws {
        let image = XCUIScreen.main.screenshot().image
        let size = CGSize(width: (image.size.width * height / image.size.height).rounded(), height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        try data.write(to: URL(filePath: try environment("SUMFOLD_SCREENSHOTS")).appending(path: "\(name).png"))
    }

    private func environment(_ name: String) throws -> String {
        try XCTUnwrap(ProcessInfo.processInfo.environment[name], "run this with make screenshots")
    }
}
