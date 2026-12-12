import AppKit
import SumfoldEngine
import SumfoldLibrary
import UniformTypeIdentifiers

extension UTType {
    /// 按扩展名查到 project.yml 里 UTExportedTypeDeclarations 声明的类型，标识符只写在那里。账单只读 UTF-8，
    /// 所以符合 utf8-plain-text。
    static let sumfoldBill: UTType = {
        guard let type = UTType(filenameExtension: Library.billExtension, conformingTo: .utf8PlainText) else {
            preconditionFailure("the .\(Library.billExtension) type does not conform to utf8-plain-text")
        }
        return type
    }()
}

nonisolated enum SidebarItem: Hashable {
    case allBills
    case folder(URL)
}

nonisolated enum LibraryItem: Hashable {
    case bill(URL)
    case folder(URL)

    var url: URL {
        switch self {
        case .bill(let url), .folder(let url): url
        }
    }

    var folder: URL? {
        if case .folder(let url) = self { return url }
        return nil
    }
}

struct UnsavedSwitch {
    var target: URL?
    var message: String
}

nonisolated struct LibrarySnapshot: Sendable {
    var tree: Folder
    var totals: [URL: FolderTotal]
    /// 文件夹 `path` 到 `.sumfold-order` 内容的映射，只包含存在这个文件的文件夹。
    var manualOrders: [String: [String]]
}

struct BillGroup: Identifiable {
    var id: URL
    /// nil 表示选中文件夹自己的账单，不显示组标题。
    var name: String?
    var total: FolderTotal?
    var bills: [Bill]
}

@Observable
final class LibraryModel {
    private static let rootKey = "LibraryRootPath"
    private static let precisionKey = "Precision"
    static let defaultPrecision = 2
    static let precisionRange = 0...10
    private static let symbolPositionKey = "CurrencySymbolPosition"
    private static let currencyKey = "DisplayCurrency"
    private static let sortKey = "BillSort"
    // 文件夹的键是相对资料库根目录的路径；文件名不能含「/」，所以单独一个「/」不会和任何文件夹冲突。
    private static let allBillsSortKey = "/"
    private static let bundleID = Bundle.main.bundleIdentifier ?? "app.sumfold.Sumfold"
    // 只为下一次检查是否到期而醒来，真正的刷新间隔由 RatesStatus.shouldRefresh 决定。
    private static let ratesCheckInterval = Duration.seconds(60)

    private(set) var root: URL?
    private(set) var tree: Folder?
    private(set) var folderTotals: [URL: FolderTotal] = [:]
    private(set) var manualOrders: [String: [String]] = [:]
    /// 相对路径到 `BillSort.rawValue` 的映射，镜像偏好里的 `BillSort`。在应用内改名或移动文件夹时键跟着改；
    /// 在 Finder 里改名或移动的文件夹查不到，回到默认排序（docs/prd.md 3.3）。
    private var sorts: [String: String]
    private(set) var scanError: String?

    var sidebarSelection: SidebarItem? = .allBills
    var selectedBill: URL? {
        didSet { openSelectedBill() }
    }
    private(set) var document: BillDocument?
    /// 最近新建的账单的文档，它的编辑区出现时直接拿到键盘焦点。
    private(set) var newBillDocument: ObjectIdentifier?
    var isChoosingRoot = false
    var renaming: URL?
    var renameText = ""
    var errorMessage: String?
    var unsavedSwitch: UnsavedSwitch?

    var currency: String {
        didSet {
            UserDefaults.standard.set(currency, forKey: Self.currencyKey)
            Task { await rescan() }
        }
    }
    var precision: Int {
        didSet {
            UserDefaults.standard.set(precision, forKey: Self.precisionKey)
            document?.precision = precision
            Task { await rescan() }
        }
    }
    var symbolPosition: CurrencySymbolPosition {
        didSet {
            UserDefaults.standard.set(symbolPosition.rawValue, forKey: Self.symbolPositionKey)
            document?.symbolPosition = symbolPosition
            Task { await rescan() }
        }
    }
    private(set) var rates = ExchangeRates.builtIn
    private(set) var ratesStatus: RatesStatus
    private(set) var apiKey: String?
    private(set) var apiKeyError: String?
    private(set) var isRefreshingRates = false

    var settingsTab = SettingsTab.general

    private var watchTask: Task<Void, Never>?
    private var scanGeneration = 0
    private let keyStore = APIKeyStore(service: bundleID)
    private let ratesCacheDirectory = URL.cachesDirectory.appending(path: bundleID, directoryHint: .isDirectory)
    private var refreshTask: Task<Void, Never>?
    private var ratesGeneration = 0

    init() {
        // 只读一次，和下面的 root 一样，因为启动参数在整个运行期间覆盖已保存的值。
        let defaults = UserDefaults.standard
        // integer(forKey:) 也能解析 `-Precision 4` 这种以字符串传入的启动参数。
        let saved =
            defaults.object(forKey: Self.precisionKey) == nil
            ? Self.defaultPrecision : defaults.integer(forKey: Self.precisionKey)
        precision = min(max(saved, Self.precisionRange.lowerBound), Self.precisionRange.upperBound)
        symbolPosition =
            defaults.string(forKey: Self.symbolPositionKey).flatMap(CurrencySymbolPosition.init(rawValue:)) ?? .before
        currency = defaults.string(forKey: Self.currencyKey) ?? Locale.current.currency?.identifier ?? "USD"
        sorts = defaults.dictionary(forKey: Self.sortKey) as? [String: String] ?? [:]
        ratesStatus = RatesStatus(snapshot: RatesCache.load(from: ratesCacheDirectory))
        do {
            apiKey = try keyStore.read()
        } catch {
            apiKeyError = Self.message(for: error)
        }
        updateRates()
        startRefreshing()
        // 只读一次。`-LibraryRootPath` 启动参数在整个运行期间覆盖已保存的值，
        // `chooseRoot` 之后再读会撤销用户的选择。
        if let path = UserDefaults.standard.string(forKey: Self.rootKey), !path.isEmpty {
            errorMessage = open(URL(filePath: path, directoryHint: .isDirectory))
        }
    }

    /// - Returns: 出错时的说明，由调用方显示在自己的窗口里。从设置页更改时主窗口可能关着，它的弹窗看不到。
    func chooseRoot(_ url: URL) -> String? {
        // 不走 saveDocument()，因为它把错误写进 errorMessage，主窗口下次打开时会再弹一次。
        do {
            try document?.save()
        } catch {
            return Self.message(for: error)
        }
        UserDefaults.standard.set(url.path, forKey: Self.rootKey)
        return open(url)
    }

    private func open(_ url: URL) -> String? {
        root = url
        tree = nil
        folderTotals = [:]
        manualOrders = [:]
        scanError = nil
        sidebarSelection = .allBills
        selectedBill = nil
        watchTask?.cancel()
        // 先开始监听再首次扫描，扫描期间发生的变化会再触发一次扫描。
        let changes: AsyncStream<Void>
        var warning: String?
        do {
            changes = try DirectoryWatcher.changes(of: url)
        } catch {
            // 没有监听也能用，只是应用外的改动要等下一次应用内操作才出现，所以照常扫描，只提示一次。
            warning = Self.message(for: error)
            changes = AsyncStream { $0.finish() }
        }
        watchTask = Task { [weak self] in
            await self?.rescan()
            for await _ in changes {
                await self?.rescan()
            }
        }
        return warning
    }

    func rescan() async {
        guard let root else { return }
        scanGeneration += 1
        let generation = scanGeneration
        let result: Result<LibrarySnapshot, any Error>
        do {
            result = .success(
                try await Self.load(
                    root, currency: currency, precision: precision, symbolPosition: symbolPosition, rates: rates))
        } catch {
            result = .failure(error)
        }
        guard generation == scanGeneration, root == self.root else { return }
        switch result {
        case .success(let snapshot):
            tree = snapshot.tree
            folderTotals = snapshot.totals
            manualOrders = snapshot.manualOrders
            scanError = nil
            pruneSelection()
        case .failure(let error):
            scanError = error.localizedDescription
            // 根目录没了还显示旧树，编辑会一直静默写不进去；清掉树，界面显示「无法打开资料库」。
            if !FileManager.default.fileExists(atPath: root.path) {
                tree = nil
                folderTotals = [:]
                manualOrders = [:]
                selectedBill = nil
            }
        }
        // 只读打开的那一个文件，不依赖整树扫描成功。放在套用快照之后，因为保存可能让账单跟着标题改名，
        // 改名后的路径不在这次快照里，先套快照再改名，选中项才不会被 pruneSelection 清掉。
        do {
            try document?.reloadFromDisk()
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    @concurrent
    private nonisolated static func load(
        _ root: URL, currency: String, precision: Int, symbolPosition: CurrencySymbolPosition, rates: ExchangeRates
    ) async throws -> LibrarySnapshot {
        let tree = try Library.scan(root, precision: precision, rates: rates, symbolPosition: symbolPosition)
        var totals: [URL: FolderTotal] = [:]
        var orders: [String: [String]] = [:]
        func collect(_ folder: Folder) {
            totals[folder.url] = folder.total(
                in: currency, rates: rates, precision: precision, symbolPosition: symbolPosition)
            let order = Library.manualOrder(in: folder.url)
            if !order.isEmpty { orders[folder.url.path] = order }
            for child in folder.folders { collect(child) }
        }
        collect(tree)
        return LibrarySnapshot(tree: tree, totals: totals, manualOrders: orders)
    }

    /// 把选中项指向扫描得到的 URL，项目已不存在则清空。按路径比较，因为文件操作构造的 URL
    /// 可能和扫描结果不同，例如末尾多一个斜杠。
    private func pruneSelection() {
        if let selected = selectedBill {
            let match = allBills.first { $0.url.path == selected.path }?.url
            if match != selected { selectedBill = match }
        }
        if case .folder(let url) = sidebarSelection {
            let match = folder(at: url).map { SidebarItem.folder($0.url) } ?? .allBills
            if match != sidebarSelection { sidebarSelection = match }
        }
    }

    // MARK: The open bill

    // 路径相同时沿用已打开的文档，例如重新扫描后 `pruneSelection` 重新赋值，保留光标和撤销历史。
    private func openSelectedBill() {
        if let document, let selectedBill, let current = document.currentURL(of: selectedBill) {
            if current.path == selectedBill.path {
                document.url = selectedBill
            } else {
                // 跟着标题改名后、重新扫描完成前，列表里的行还是改名前的路径；点它按旧路径重开会报「文件不存在」。
                self.selectedBill = current
            }
            return
        }
        if let document {
            do {
                try document.save()
            } catch {
                // 未保存的文本只存在于这个文档里，先留在屏幕上，用户可以复制、重试，或明确放弃修改再切换。
                unsavedSwitch = UnsavedSwitch(target: selectedBill, message: Self.message(for: error))
                selectedBill = document.url
                return
            }
        }
        document = nil
        // 释放后的地址会被新文档复用，不清掉的话点开别的账单也会抢走焦点。
        newBillDocument = nil
        guard let selectedBill else { return }
        do {
            let document = try BillDocument(
                url: selectedBill, precision: precision, rates: rates, symbolPosition: symbolPosition)
            document.onRename = { [weak self] old, new in self?.billDidRename(from: old, to: new) }
            self.document = document
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    func discardUnsavedChanges(andOpen target: URL?) {
        document = nil
        selectedBill = target
    }

    private func billDidRename(from old: URL, to new: URL) {
        relocate(old, to: new)
        // 在途的扫描读的是改名前的磁盘，套用它会因为找不到新路径而清掉选中项。
        scanGeneration += 1
        Task { await rescan() }
    }

    /// - Returns: false 表示编辑没能写入，调用方必须保持文档打开。
    @discardableResult
    func saveDocument() -> Bool {
        do {
            try document?.save()
            return true
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
    }

    func reportSaveError(_ error: any Error) {
        errorMessage = Self.message(for: error)
    }

    // MARK: Exchange rates

    var ratesSource: RatesSource {
        apiKey == nil ? .builtIn : ratesStatus.source
    }

    func saveAPIKey(_ key: String) throws(KeychainError) {
        if key.isEmpty {
            try keyStore.delete()
        } else {
            try keyStore.save(key)
        }
        apiKey = key.isEmpty ? nil : key
        apiKeyError = nil
        // 旧 key 还在途中的刷新结果作废。
        ratesGeneration += 1
        isRefreshingRates = false
        updateRates()
        startRefreshing()
    }

    func refreshRates() async {
        guard let apiKey else { return }
        ratesGeneration += 1
        let generation = ratesGeneration
        isRefreshingRates = true
        let status = await ratesStatus.refreshed(
            apiKey: apiKey, session: .shared, cacheDirectory: ratesCacheDirectory)
        // 失败不提示，状态里留着原因给设置页。
        guard generation == ratesGeneration else { return }
        isRefreshingRates = false
        ratesStatus = status
        updateRates()
    }

    private func startRefreshing() {
        refreshTask?.cancel()
        guard apiKey != nil else { return }
        refreshTask = Task { [weak self] in
            var atLaunch = true
            while !Task.isCancelled {
                if let self, ratesStatus.shouldRefresh(atLaunch: atLaunch, now: .now) {
                    await refreshRates()
                }
                atLaunch = false
                try? await Task.sleep(for: Self.ratesCheckInterval)
            }
        }
    }

    private func updateRates() {
        let rates = apiKey == nil ? ExchangeRates.builtIn : ratesStatus.snapshot?.rates ?? .builtIn
        guard rates != self.rates else { return }
        self.rates = rates
        document?.rates = rates
        Task { await rescan() }
    }

    // MARK: Reading the tree

    var allBills: [Bill] { tree.map(Self.bills(under:)) ?? [] }

    var allFolders: [Folder] { tree.map(Self.folders(under:)) ?? [] }

    func folder(at url: URL) -> Folder? {
        allFolders.first { $0.url.path == url.path }
    }

    var billGroups: [BillGroup] {
        guard let tree else { return [] }
        var groups: [BillGroup] = []
        if case .folder(let url) = sidebarSelection, let folder = folder(at: url) {
            if !folder.bills.isEmpty {
                groups.append(BillGroup(id: folder.url, bills: folder.bills))
            }
            for child in folder.folders {
                groups.append(
                    BillGroup(
                        id: child.url, name: child.name, total: folderTotals[child.url],
                        bills: Self.bills(under: child)))
            }
        } else {
            let bills = Self.bills(under: tree)
            if !bills.isEmpty { groups.append(BillGroup(id: tree.url, bills: bills)) }
        }
        // 名称排序比行上显示的文字，重名要跨分组判断，所以对整个列表算一次，和 BillList 显示的一致。
        let titles = Bill.listTitles(groups.flatMap(\.bills))
        let sort = sort
        return groups.map { group in
            var group = group
            group.bills = sort.sorted(
                group.bills, currency: currency, rates: rates, manualOrders: manualOrders, titles: titles)
            return group
        }
    }

    var sort: BillSort {
        get { sorts[sortKey].flatMap(BillSort.init(rawValue:)) ?? .name }
        set {
            sorts[sortKey] = newValue.rawValue
            UserDefaults.standard.set(sorts, forKey: Self.sortKey)
        }
    }

    private var sortKey: String {
        guard case .folder(let url) = sidebarSelection, let root else { return Self.allBillsSortKey }
        return Self.relativePath(of: url, in: root)
    }

    private static func relativePath(of url: URL, in root: URL) -> String {
        url.standardizedFileURL.pathComponents.dropFirst(root.standardizedFileURL.pathComponents.count)
            .joined(separator: "/")
    }

    func reorder(_ old: [Bill], to bills: [Bill]) {
        // 打开的账单跟着标题改名后、重新扫描完成前，分组里还是改名前的文件名；照写会冲掉改名时写进顺序文件的新名字。
        func current(_ bills: [Bill]) -> [Bill] {
            bills.map { bill in
                var bill = bill
                if let url = document?.currentURL(of: bill.url) { bill.url = url }
                return bill
            }
        }
        let changed = Library.manualOrderChanges(from: current(old), to: current(bills))
        guard !changed.isEmpty else { return }
        // 在途的扫描读的是拖动前的顺序文件，套用它列表会跳回去。
        scanGeneration += 1
        // 先改内存里的顺序，列表不用等重新扫描完才动，松手时不会先跳回原位。
        manualOrders.merge(changed) { $1 }
        do {
            for (folder, order) in changed {
                try Library.saveManualOrder(order, in: URL(filePath: folder, directoryHint: .isDirectory))
            }
        } catch {
            errorMessage = Self.message(for: error)
        }
        // 写失败时重新扫描会把内存里的顺序换回磁盘上的。
        Task { await rescan() }
    }

    func displayPath(of folder: URL) -> String {
        guard let root else { return folder.lastPathComponent }
        let components = folder.standardizedFileURL.pathComponents.dropFirst(
            root.standardizedFileURL.pathComponents.count)
        return components.isEmpty ? root.lastPathComponent : components.joined(separator: " / ")
    }

    private static func bills(under folder: Folder) -> [Bill] {
        folder.bills + folder.folders.flatMap(bills(under:))
    }

    private static func folders(under folder: Folder) -> [Folder] {
        [folder] + folder.folders.flatMap(folders(under:))
    }

    // MARK: File operations

    var selectedFolder: URL? {
        if case .folder(let url) = sidebarSelection { return url }
        return nil
    }

    private var targetFolder: URL? { selectedFolder ?? root }

    func newBill(in folder: URL? = nil) {
        guard let folder = folder ?? shownSelectedBill?.deletingLastPathComponent() ?? targetFolder else { return }
        perform {
            selectedBill = try Library.createBill(in: folder, base: String(localized: "Untitled"))
            newBillDocument = document.map(ObjectIdentifier.init)
            // 新账单在当前列表里看得到时不切换侧栏，例如放在深层文件夹分组里。
            if !isShown(folder) { sidebarSelection = .folder(folder) }
        }
    }

    private func isShown(_ folder: URL) -> Bool {
        Library.listShowsBills(in: folder, whenSelected: selectedFolder)
    }

    /// 出现在当前列表里的选中账单。切换侧栏不会清掉选中账单，它可能已经不在当前列表里，
    /// 这时新建账单不该放到它旁边，⌘⌫ 也不该把看不到的它移到废纸篓。
    var shownSelectedBill: URL? {
        selectedBill.flatMap { isShown($0.deletingLastPathComponent()) ? $0 : nil }
    }

    func newFolder(in folder: URL? = nil) {
        guard let folder = folder ?? targetFolder else { return }
        perform { beginRename(try Library.createFolder(in: folder, base: String(localized: "Untitled Folder"))) }
    }

    func beginRename(_ folder: URL) {
        renaming = folder
        renameText = folder.lastPathComponent
    }

    func commitRename(_ url: URL) {
        renaming = nil
        perform { relocate(url, to: try Library.rename(url, to: renameText)) }
    }

    func move(_ url: URL, into folder: URL) {
        perform(on: url) { relocate($0, to: try Library.move($0, into: folder)) }
    }

    func trash(_ url: URL) {
        perform(on: url) { _ = try Library.trash($0) }
    }

    func showInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([document?.currentURL(of: url) ?? url])
    }

    func importItems() {
        guard let root, let folder = targetFolder else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.sumfoldBill, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = String(localized: "Import")
        guard panel.runModal() == .OK else { return }
        perform {
            let result = Library.importItems(panel.urls, into: folder, libraryRoot: root)
            // 导入文件夹时不选里面的账单，因为列表按各自的排序方式排，哪一张是第一张没有明确答案。
            if let first = result.imported.first(where: { $0.pathExtension == Library.billExtension }) {
                selectedBill = first
            }
            if !result.failures.isEmpty {
                errorMessage = result.failures.map { Self.message(for: $0.error) }.joined(separator: "\n")
            }
        }
    }

    func exportItem(_ url: URL) {
        guard let root else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Export")
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        // 经 perform(on:) 先保存，这样账单的未保存改动会随文件一起导出，保存引起的改名也会跟上。
        perform(on: url) { _ = try Library.export($0, to: destination, libraryRoot: root) }
    }

    func copyTotal(of bill: Bill) {
        guard let total = bill.total else { return }
        copy(total.result)
    }

    func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    /// 执行文件操作，报告错误，并立即重新扫描，不等监听触发。先保存打开的账单，
    /// 这样最新的文本会随文件一起移动或进入废纸篓。
    private func perform(_ operation: () throws -> Void) {
        guard saveDocument() else { return }
        // 在途的扫描读的是操作前的磁盘，套用它会清掉刚设好的选中项。
        scanGeneration += 1
        do {
            try operation()
        } catch {
            errorMessage = Self.message(for: error)
        }
        Task { await rescan() }
    }

    /// 同 `perform`，操作对象是 `url`。保存可能让打开的账单跟着标题改名，菜单或导出面板开着时自动保存
    /// 也可能已经改过名。如果 `url` 指向打开的账单，包括改名前的路径，`operation` 会拿到保存之后的路径。
    private func perform(on url: URL, _ operation: (URL) throws -> Void) {
        perform { try operation(document?.currentURL(of: url) ?? url) }
    }

    private func relocate(_ old: URL, to new: URL) {
        func moved(_ url: URL) -> URL? {
            Library.relocatedPath(url.path, from: old.path, to: new.path).map { URL(filePath: $0) }
        }
        // 先改 document.url。selectedBill 的 didSet 看到路径相同才沿用文档，撤销历史和光标才能保留。
        if let document, let url = moved(document.url) { document.url = url }
        if let selected = selectedBill, let url = moved(selected) { selectedBill = url }
        if case .folder(let folder) = sidebarSelection, let url = moved(folder) { sidebarSelection = .folder(url) }
        if let root {
            let relocated = BillSort.relocatingKeys(
                sorts, from: Self.relativePath(of: old, in: root), to: Self.relativePath(of: new, in: root))
            if relocated != sorts {
                sorts = relocated
                UserDefaults.standard.set(sorts, forKey: Self.sortKey)
            }
        }
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case LibraryError.invalidName(let name):
            String(
                localized:
                    "The name \"\(name)\" can't be used. Names can't be empty, start with a period, or contain \"/\" or \":\"."
            )
        case LibraryError.moveIntoItself:
            String(localized: "A folder can't be moved into itself.")
        case LibraryError.notABill(let name):
            String(localized: "\"\(name)\" isn't a .\(Library.billExtension) file, so it can't be imported.")
        case LibraryError.alreadyInLibrary(let name):
            String(localized: "\"\(name)\" is already in the library.")
        case LibraryError.copyIntoItself(let name):
            String(localized: "\"\(name)\" contains the folder it would be imported into.")
        case LibraryError.exportIntoLibrary:
            String(localized: "Choose a folder outside the library to export to.")
        case DirectoryWatcherError.unavailable:
            String(
                localized:
                    "Sumfold can't watch the library folder, so changes made outside Sumfold won't appear automatically."
            )
        case let error as KeychainError:
            message(for: error)
        default:
            error.localizedDescription
        }
    }

    static func message(for error: KeychainError) -> String {
        let detail = error.systemMessage ?? String(localized: "Unknown error")
        return String(localized: "Keychain error \(error.status): \(detail)")
    }
}
