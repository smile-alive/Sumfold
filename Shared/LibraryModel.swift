import SumfoldEngine
import SumfoldLibrary
import UniformTypeIdentifiers

#if os(macOS)
    import AppKit
#elseif os(iOS)
    import UIKit
#endif

extension UTType {
    /// 类型标识符只在 project.yml 中声明。
    nonisolated static let sumfoldBill: UTType = {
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

enum FolderNaming {
    case create(in: URL)
    case rename(URL)
}

struct Failure {
    var title: String
    var message: String
}

struct UnsavedSwitch {
    var target: URL?
    var message: String
}

struct BillSection: Identifiable {
    var group: DateGroup?
    var bills: [Bill]

    var id: String { group.map { "\($0)" } ?? "all" }
}

struct BillListing {
    var sections: [BillSection]
    /// 每张账单在列表里显示的文字，重名时换成文件名。
    var titles: [URL: String]

    /// 树没变时数组共享同一块存储，比较很快。日期分组跨天会变，所以带上日期。
    struct Key: Equatable {
        var tree: Folder?
        var searchText: String
        var selection: SidebarItem?
        var settings: ListSettings
        var currency: String
        var rates: ExchangeRates
        var day: Date
    }
}

@Observable
final class LibraryModel {
    private static let precisionKey = "Precision"
    static let defaultPrecision = 2
    /// 利率、单价最多用到四到六位，再多只是噪声。
    static let precisionRange = 0...6
    private static let currencyKey = "DisplayCurrency"
    private static let listSettingsKey = "ListSettings"
    // 文件夹键是相对路径，不会与单独的斜杠冲突。
    private static let allBillsKey = "/"
    private static let bundleID = Bundle.main.bundleIdentifier ?? "app.sumfold.Sumfold"

    private(set) var root: URL?
    private(set) var tree: Folder?
    /// 按相对路径保存设置。只有在应用内移动或改名时才能同步更新路径。
    private var allListSettings: [String: ListSettings] {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(allListSettings), forKey: Self.listSettingsKey)
        }
    }
    private(set) var scanError: String?
    @ObservationIgnored private var cachedListing: (key: BillListing.Key, listing: BillListing)?

    var sidebarSelection: SidebarItem? = .allBills {
        didSet { galleryDocument = nil }
    }
    var searchText = "" {
        didSet { if !searchText.isEmpty { galleryDocument = nil } }
    }
    /// 用文档身份跟踪打开的账单，避免标题改名时退回画廊。
    var galleryDocument: ObjectIdentifier?
    var isSearchFocusRequested = false
    var selectedBill: URL? {
        didSet { openSelectedBill() }
    }
    private(set) var document: BillDocument?
    private(set) var newBillDocument: ObjectIdentifier?
    var isChoosingRoot = false
    var folderNaming: FolderNaming?
    var folderName = ""
    var failure: Failure?
    /// iOS 启动时打不开上次的文件夹。弹框一关就看不到原因，所以常驻在列表顶部。
    private(set) var rootWarning: String?
    var unsavedSwitch: UnsavedSwitch?

    /// 换算币种只影响金额排序，无需重新扫描。
    var currency: String {
        didSet { UserDefaults.standard.set(currency, forKey: Self.currencyKey) }
    }
    var precision: Int {
        didSet {
            UserDefaults.standard.set(precision, forKey: Self.precisionKey)
            document?.precision = precision
            Task { await rescan() }
        }
    }
    let ratesModel = RatesModel(bundleID: bundleID)
    var rates: ExchangeRates { ratesModel.rates }

    /// 平台各自实现：macOS 存路径，iOS 存 security-scoped bookmark。
    var rootStore = LibraryRootStore()
    /// 换库时加一。根目录被移动时 root 也会变，界面靠它区分两种情况。
    private(set) var openCount = 0

    // 存储属性不能放进各端的扩展里。
    #if os(macOS)
        var settingsTab = SettingsTab.general
    #elseif os(iOS)
        /// 编辑器的汇率横幅也要能打开设置。
        var isShowingSettings = false
    #endif

    private var watchTask: Task<Void, Never>?
    private var scanGeneration = 0

    init() {
        // 启动参数始终优先于偏好。只在初始化时读取，避免覆盖用户后续的选择。
        let defaults = UserDefaults.standard
        let saved =
            defaults.object(forKey: Self.precisionKey) == nil
            ? Self.defaultPrecision : defaults.integer(forKey: Self.precisionKey)
        precision = min(max(saved, Self.precisionRange.lowerBound), Self.precisionRange.upperBound)
        currency = defaults.string(forKey: Self.currencyKey) ?? Locale.current.currency?.identifier ?? "USD"
        allListSettings =
            defaults.data(forKey: Self.listSettingsKey).flatMap {
                try? JSONDecoder().decode([String: ListSettings].self, from: $0)
            } ?? [:]
        ratesModel.onChange = { [weak self] rates in
            self?.document?.rates = rates
            Task { await self?.rescan() }
        }
        let restored = rootStore.restore()
        if let root = restored.root {
            let warning = open(root)
            if let message = restored.warning {
                #if os(iOS)
                    rootWarning = message
                #else
                    failure = Failure(title: String(localized: "Couldn't Open the Folder"), message: message)
                #endif
            } else {
                reportWatchWarning(warning)
            }
        }
    }

    /// 主窗口可能已关闭，由发起操作的窗口显示错误。
    func chooseRoot(_ url: URL) -> String? {
        // saveDocument 会让主窗口再次弹出同一错误。
        do {
            try document?.save()
            try rootStore.select(url)
        } catch {
            return Self.message(for: error)
        }
        return open(url)
    }

    /// 换库时清空位置、搜索和选中项。根目录被移动时不能调用，否则会关掉正在编辑的账单。
    func open(_ url: URL) -> String? {
        rootWarning = nil
        openCount += 1
        root = url
        tree = nil
        scanError = nil
        sidebarSelection = .allBills
        searchText = ""
        selectedBill = nil
        return startWatching()
    }

    /// 先监听再扫描，避免漏掉扫描期间的变化。返回监听失败的说明，扫描照常进行。
    @discardableResult
    func startWatching() -> String? {
        guard let root else { return nil }
        watchTask?.cancel()
        let changes: AsyncStream<URL>
        var warning: String?
        do {
            changes = try rootStore.changes(of: root)
        } catch {
            // 外部改动要等下一次扫描才可见。
            warning = Self.message(for: error)
            changes = AsyncStream { $0.finish() }
        }
        watchTask = Task { [weak self] in
            await self?.rescan()
            // 和监听时的根路径比较，不和 self.root 比：换库后旧任务残留的通知不能把根目录改回去。
            var watched = root.standardizedFileURL.path
            for await current in changes {
                guard let self, !Task.isCancelled else { return }
                if current.standardizedFileURL.path != watched {
                    watched = current.standardizedFileURL.path
                    rootDidMove(to: current)
                }
                await rescan()
            }
        }
        return warning
    }

    func reportWatchWarning(_ message: String?) {
        guard let message else { return }
        failure = Failure(title: String(localized: "Folder Changes Won't Sync"), message: message)
    }

    func stopWatching() {
        watchTask?.cancel()
        watchTask = nil
    }

    /// 根目录被外部移动或改名时，沿用新路径，打开的账单和未保存的修改都保留。
    private func rootDidMove(to new: URL) {
        guard let old = root else { return }
        root = new
        rootStore.rootDidMove(to: new)
        relocateSelection(from: old, to: new)
    }

    func rescan() async {
        guard let root else { return }
        scanGeneration += 1
        let generation = scanGeneration
        let result: Result<Folder, any Error>
        do {
            result = .success(
                try await Self.load(root, precision: precision, rates: rates))
        } catch {
            result = .failure(error)
        }
        guard generation == scanGeneration, root == self.root else { return }
        switch result {
        case .success(let scanned):
            #if os(iOS)
                tree = pendingTrash.map { Self.removing($0.url, from: scanned) } ?? scanned
            #else
                tree = scanned
            #endif
            scanError = nil
            pruneSelection()
        case .failure(let error):
            scanError = error.localizedDescription
            // 根目录不可用时清空旧列表，避免继续编辑无法保存的账单。
            // 有未保存修改时留着文档，用户还能拷走内容，不悄悄丢掉。
            if !FileManager.default.fileExists(atPath: root.path) {
                tree = nil
                if document?.hasUnsavedEdits != true { selectedBill = nil }
            }
        }
        // 重新加载可能触发保存和改名。先处理扫描结果，避免旧快照清掉新路径的选中状态。
        do {
            try document?.reloadFromDisk()
        } catch {
            fail(String(localized: "Couldn't Reload the Bill"), error)
        }
    }

    @concurrent
    private nonisolated static func load(
        _ root: URL, precision: Int, rates: ExchangeRates
    ) async throws -> Folder {
        try Library.scan(root, precision: precision, rates: rates)
    }

    /// 按路径匹配，忽略目录 URL 末尾斜杠的差异。
    private func pruneSelection() {
        if let selected = selectedBill {
            let match = allBills.first { $0.url.path == selected.path }?.url
            if match != selected { selectedBill = match }
        }
        if case .folder(let url) = sidebarSelection {
            let match = folder(at: url).map { sidebarItem(for: $0.url) } ?? .allBills
            if match != sidebarSelection { sidebarSelection = match }
        }
    }

    // MARK: The open bill

    // 复用同一路径的文档，保留光标和撤销历史。
    private func openSelectedBill() {
        if let document, let selectedBill, let current = document.currentURL(of: selectedBill) {
            if current.path == selectedBill.path {
                document.url = selectedBill
            } else {
                // 改名后到下次扫描前，列表仍指向旧路径。
                self.selectedBill = current
            }
            return
        }
        if let document {
            do {
                try document.save()
            } catch {
                // 保存失败时保留原账单，直到用户明确放弃修改。
                unsavedSwitch = UnsavedSwitch(target: selectedBill, message: Self.message(for: error))
                selectedBill = document.url
                return
            }
        }
        document = nil
        // 新文档可能复用旧文档的内存地址，导致误判焦点。
        newBillDocument = nil
        galleryDocument = nil
        guard let selectedBill else { return }
        do {
            let document = try BillDocument(
                url: selectedBill, precision: precision, rates: rates)
            document.onRename = { [weak self] old, new in self?.billDidRename(from: old, to: new) }
            self.document = document
        } catch {
            fail(String(localized: "Couldn't Open the Bill"), error)
        }
    }

    func discardUnsavedChanges(andOpen target: URL?) {
        document = nil
        selectedBill = target
    }

    private func billDidRename(from old: URL, to new: URL) {
        relocate(old, to: new)
        // 旧快照里没有新路径，会清掉选中项。
        scanGeneration += 1
        Task { await rescan() }
    }

    /// 保存失败时返回 false，调用方须保留文档。
    @discardableResult
    func saveDocument() -> Bool {
        do {
            try document?.save()
            return true
        } catch {
            reportSaveError(error)
            return false
        }
    }

    func reportSaveError(_ error: any Error) {
        fail(String(localized: "Couldn't Save the Bill"), error)
    }

    private func fail(_ title: String, _ error: any Error) {
        failure = Failure(title: title, message: Self.message(for: error))
    }

    // MARK: Reading the tree

    var allBills: [Bill] { tree.map(Self.bills(under:)) ?? [] }

    var allFolders: [Folder] { tree.map(Self.folders(under:)) ?? [] }

    func folder(at url: URL) -> Folder? {
        allFolders.first { $0.url.path == url.path }
    }

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private var listedBills: [Bill] {
        guard let tree else { return [] }
        if isSearching { return Self.bills(under: tree).filter { $0.matches(searchText) } }
        if case .folder(let url) = sidebarSelection { return folder(at: url)?.bills ?? [] }
        return Self.bills(under: tree)
    }

    /// 列表每次刷新、每点选一行都会读它。过滤、排序和算标题要遍历整个库，输入没变时用上次的结果。
    /// 读取时仍会碰到每个输入，Observation 照常记下依赖。
    var billListing: BillListing {
        let settings = listSettings
        let key = BillListing.Key(
            tree: tree, searchText: searchText, selection: sidebarSelection, settings: settings, currency: currency,
            rates: rates, day: Calendar.current.startOfDay(for: .now))
        if let cachedListing, cachedListing.key == key { return cachedListing.listing }
        let bills = listedBills
        let titles = Bill.listTitles(bills)
        let sorted = settings.sort.sorted(
            bills, reversed: settings.reversed, currency: currency, rates: rates, titles: titles)
        let sections: [BillSection] =
            if sorted.isEmpty {
                []
            } else if settings.effectiveGroupsByDate {
                DateGroup.grouping(sorted, by: settings.sort, now: .now, calendar: .current)
                    .map { BillSection(group: $0.group, bills: $0.bills) }
            } else {
                [BillSection(bills: sorted)]
            }
        let listing = BillListing(sections: sections, titles: titles)
        cachedListing = (key, listing)
        return listing
    }

    /// 搜索结果沿用全部账单的列表设置。
    var listSettings: ListSettings {
        get { allListSettings[listSettingsKey] ?? ListSettings() }
        set { allListSettings[listSettingsKey] = newValue.isDefault ? nil : newValue }
    }

    private var listSettingsKey: String {
        guard !isSearching, case .folder(let url) = sidebarSelection, let root else { return Self.allBillsKey }
        return Self.relativePath(of: url, in: root)
    }

    private static func relativePath(of url: URL, in root: URL) -> String {
        url.standardizedFileURL.pathComponents.dropFirst(root.standardizedFileURL.pathComponents.count)
            .joined(separator: "/")
    }

    func displayPath(of folder: URL) -> String {
        guard let root else { return folder.lastPathComponent }
        let components = folder.standardizedFileURL.pathComponents.dropFirst(
            root.standardizedFileURL.pathComponents.count)
        return components.isEmpty ? "Sumfold" : components.joined(separator: " / ")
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

    private func isRoot(_ url: URL) -> Bool {
        root?.standardizedFileURL.path == url.standardizedFileURL.path
    }

    /// 根目录对应全部账单，不能成为重命名或移到废纸篓的目标。
    private func sidebarItem(for folder: URL) -> SidebarItem {
        isRoot(folder) ? .allBills : .folder(folder)
    }

    func newBill(in folder: URL? = nil) {
        guard let folder = folder ?? shownSelectedBill?.deletingLastPathComponent() ?? targetFolder else { return }
        perform(String(localized: "Couldn't Create the Bill")) {
            selectedBill = try Library.createBill(in: folder, base: String(localized: "Untitled"))
            newBillDocument = document.map(ObjectIdentifier.init)
            // 空白账单匹配不到搜索词。
            searchText = ""
            if !Library.listShowsBills(in: folder, whenSelected: selectedFolder) {
                sidebarSelection = sidebarItem(for: folder)
            }
            galleryDocument = newBillDocument
        }
    }

    func openInGallery(_ bill: URL) {
        selectedBill = bill
        // 如果保存失败，模型仍指向原账单。
        guard let document, document.url.path == bill.path else { return }
        galleryDocument = ObjectIdentifier(document)
    }

    /// 切换位置或搜索后，选中项可能不可见。文件命令只能操作当前列表里的账单。
    var shownSelectedBill: URL? {
        guard let selectedBill else { return nil }
        if isSearching {
            let isListed = billListing.sections.contains { $0.bills.contains { $0.url.path == selectedBill.path } }
            return isListed ? selectedBill : nil
        }
        return Library.listShowsBills(in: selectedBill.deletingLastPathComponent(), whenSelected: selectedFolder)
            ? selectedBill : nil
    }

    /// 先问名称，确认后才创建。
    func newFolder(in folder: URL? = nil) {
        guard let folder = folder ?? targetFolder else { return }
        folderNaming = .create(in: folder)
        folderName = String(localized: "Untitled Folder")
    }

    func beginRename(_ folder: URL) {
        folderNaming = .rename(folder)
        folderName = folder.lastPathComponent
    }

    var canCommitFolderName: Bool { !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func commitFolderName(_ naming: FolderNaming) {
        folderNaming = nil
        switch naming {
        case .create(let parent):
            perform(String(localized: "Couldn't Create the Folder")) {
                _ = try Library.createFolder(in: parent, base: folderName)
            }
        case .rename(let url):
            guard !isRoot(url) else { return assertionFailure("renaming the library root") }
            perform(String(localized: "Couldn't Rename the Folder")) {
                relocate(url, to: try Library.rename(url, to: folderName))
            }
        }
    }

    func move(_ url: URL, into folder: URL) {
        perform(String(localized: "Couldn't Move"), on: url) { relocate($0, to: try Library.move($0, into: folder)) }
    }

    func trash(_ url: URL) {
        perform(String(localized: "Couldn't Delete"), on: url) { _ = try Library.trash($0) }
    }

    #if os(iOS)
        struct PendingTrash: Identifiable {
            let id = UUID()
            let url: URL
            let title: String
        }

        /// 删除先只从列表隐藏，提示条收起后才移到废纸篓：iCloud 的废纸篓在授权文件夹之外，移不回来。
        /// 已知限制：等待期间 app 被系统终止，账单不会被删除。
        private(set) var pendingTrash: PendingTrash?
        private var pendingTrashTask: Task<Void, Never>?
        /// 摇一摇撤销删除用，由 `TrashUndoResponder` 交给系统。
        @ObservationIgnored let trashUndoManager = UndoManager()

        func trashBill(_ url: URL, title: String) {
            commitPendingTrash()
            let url = document?.currentURL(of: url) ?? url
            if selectedBill?.path == url.path { selectedBill = nil }
            // 关闭时保存失败会留在账单页，这时不删。
            guard selectedBill?.path != url.path else { return }
            pendingTrash = PendingTrash(url: url, title: title)
            tree = tree.map { Self.removing(url, from: $0) }
            trashUndoManager.registerUndo(withTarget: self) { $0.undoTrash() }
            trashUndoManager.setActionName(String(localized: "Delete"))
            // 提示条 5 秒后收起，VoiceOver 不播报就听不到还能撤销。
            AccessibilityNotification.Announcement(String(localized: "Deleted \"\(title)\"")).post()
            pendingTrashTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                self?.commitPendingTrash()
            }
        }

        func undoTrash() {
            pendingTrashTask?.cancel()
            // 摇一摇撤销时栈正在出栈，这一步已经清空。
            if !trashUndoManager.isUndoing { trashUndoManager.removeAllActions() }
            pendingTrash = nil
            Task { await rescan() }
        }

        /// 提示条到时、再删一份或 app 进入后台时，真正移到废纸篓。
        func commitPendingTrash() {
            pendingTrashTask?.cancel()
            guard let pending = pendingTrash else { return }
            // 真正删除后撤销菜单不能再指向这份账单。
            trashUndoManager.removeAllActions()
            pendingTrash = nil
            perform(String(localized: "Couldn't Delete"), on: pending.url) { _ = try Library.trash($0) }
        }

        private static func removing(_ url: URL, from folder: Folder) -> Folder {
            var folder = folder
            folder.bills.removeAll { $0.url.path == url.path }
            folder.folders = folder.folders.map { removing(url, from: $0) }
            return folder
        }
    #endif

    #if os(macOS)
        func importItems() {
            guard let root, let folder = targetFolder else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.sumfoldBill, .folder]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = true
            panel.prompt = String(localized: "Import")
            guard panel.runModal() == .OK else { return }
            perform(String(localized: "Couldn't Import")) {
                let result = Library.importItems(panel.urls, into: folder, libraryRoot: root)
                // 导入文件夹时保留选中项，文件夹内的第一份账单取决于排序。
                if let first = result.imported.first(where: { $0.pathExtension == Library.billExtension }) {
                    selectedBill = first
                }
                if !result.failures.isEmpty {
                    failure = Failure(
                        title: String(localized: "Couldn't Import"),
                        message: result.failures.map { Self.message(for: $0.error) }.joined(separator: "\n"))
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
            perform(String(localized: "Couldn't Export"), on: url) {
                _ = try Library.export($0, to: destination, libraryRoot: root)
            }
        }
    #endif

    func copyTotal(of bill: Bill) {
        guard let total = bill.total else { return }
        copy(total.result)
    }

    func copy(_ string: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(string, forType: .string)
        #elseif os(iOS)
            UIPasteboard.general.string = string
        #endif
    }

    /// 移动、删除或导出前先保存，确保操作包含最新编辑。
    private func perform(_ title: String, _ operation: () throws -> Void) {
        guard saveDocument() else { return }
        // 操作前的扫描结果会清掉新选中项。
        scanGeneration += 1
        do {
            try operation()
        } catch {
            fail(title, error)
        }
        Task { await rescan() }
    }

    /// 菜单或面板打开期间，自动保存可能触发改名。操作时要用保存后的路径。
    private func perform(_ title: String, on url: URL, _ operation: (URL) throws -> Void) {
        guard !isRoot(url) else { return assertionFailure("operating on the library root") }
        perform(title) { try operation(document?.currentURL(of: url) ?? url) }
    }

    private func relocate(_ old: URL, to new: URL) {
        relocateSelection(from: old, to: new)
        if let root {
            let relocated = Library.relocatingKeys(
                allListSettings, from: Self.relativePath(of: old, in: root), to: Self.relativePath(of: new, in: root))
            if relocated != allListSettings { allListSettings = relocated }
        }
    }

    /// 列表设置按相对根目录的路径保存，根目录本身移动时不用改。
    private func relocateSelection(from old: URL, to new: URL) {
        func moved(_ url: URL) -> URL? {
            Library.relocatedPath(url.path, from: old.path, to: new.path).map { URL(filePath: $0) }
        }
        // 先更新文档路径，避免 selectedBill 的 didSet 重新打开文档并清空撤销历史。
        if let document, let url = moved(document.url) { document.url = url }
        if let selected = selectedBill, let url = moved(selected) { selectedBill = url }
        if case .folder(let folder) = sidebarSelection, let url = moved(folder) { sidebarSelection = .folder(url) }
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case LibraryError.invalidName(let name):
            String(
                localized:
                    "\"\(name)\" isn't a valid name. Avoid leading dots, \"/\" or \":\", and extensions like .app."
            )
        case LibraryError.moveIntoItself:
            String(localized: "A folder can't be moved into itself.")
        case LibraryError.notABill(let name):
            String(localized: "\"\(name)\" isn't a .\(Library.billExtension) file, so it can't be imported.")
        case LibraryError.alreadyInLibrary(let name):
            String(localized: "\"\(name)\" is already in the library.")
        case LibraryError.copyIntoItself(let name):
            String(localized: "\"\(name)\" contains the destination folder.")
        case LibraryError.exportIntoLibrary:
            String(localized: "Choose a folder outside the library to export to.")
        case DirectoryWatcherError.unavailable:
            String(localized: "Can't watch the library folder. External changes won't update automatically.")
        default:
            error.localizedDescription
        }
    }
}
