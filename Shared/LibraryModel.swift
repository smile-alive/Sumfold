import SumfoldCore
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

struct FolderNaming: Identifiable {
    enum Action {
        case create(in: URL)
        case rename(URL)
    }

    let id = UUID()
    let action: Action
    let suggestedName: String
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

    private let defaults: UserDefaults
    private(set) var root: URL?
    /// 最近一次扫描的磁盘内容。除了扫描，只有移到废纸篓成功后会修改它。
    private var scannedTree: Folder?
    /// `scannedTree` 的合计用的汇率。和当前汇率相同时，下一次扫描才能沿用没变的账单。
    @ObservationIgnored private var scannedRates: ExchangeRates?
    /// 界面显示的树：磁盘内容减去等待删除的账单。
    var tree: Folder? {
        #if os(iOS)
            trashQueue.reduce(scannedTree) { tree, pending in tree.map { Self.removing(pending.urls, from: $0) } }
        #else
            scannedTree
        #endif
    }
    /// 按相对路径保存设置。只有在应用内移动或改名时才能同步更新路径。
    private var allListSettings: [String: ListSettings] {
        didSet { defaults.set(try? JSONEncoder().encode(allListSettings), forKey: Self.listSettingsKey) }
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
    /// 切换账单要读新文档、保存旧文档，两步都在主 actor 之外。各次切换按顺序排队，每次处理当时的选中项。
    @ObservationIgnored private var documentSwitch: Task<Void, Never>?
    /// 打开失败的账单，扫描发现它可读后自动再打开一次。界面清掉它表示用户已经去了别处，不用再打开。
    @ObservationIgnored var failedBill: URL?
    private(set) var newBillDocument: ObjectIdentifier?
    /// 编辑器创建时就决定是否获取焦点，所以新建的账单一打开就要标记，不能等切换完成。
    @ObservationIgnored private var newBillToOpen: URL?
    var isChoosingRoot = false
    var folderNaming: FolderNaming?
    var failure: Failure?
    /// iOS 启动时打不开上次的文件夹。弹框一关就看不到原因，所以常驻在列表顶部。
    private(set) var rootWarning: String?
    var unsavedSwitch: UnsavedSwitch?

    /// 换算币种只影响金额排序，无需重新扫描。
    var currency: String {
        didSet { defaults.set(currency, forKey: Self.currencyKey) }
    }
    /// 列表里的合计存数值，显示时才格式化，无需重新扫描。
    var precision: Int {
        didSet {
            defaults.set(precision, forKey: Self.precisionKey)
            document?.precision = precision
        }
    }
    let ratesModel = RatesModel(bundleID: bundleID)
    var rates: ExchangeRates { ratesModel.rates }

    /// 平台各自实现：macOS 存路径，iOS 存 security-scoped bookmark。
    var rootStore: LibraryRootStore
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
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    private var scanGeneration = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        rootStore = LibraryRootStore(defaults: defaults)
        // 启动参数始终优先于偏好。只在初始化时读取，避免覆盖用户后续的选择。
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
            open(root)
            if let message = restored.warning {
                #if os(iOS)
                    rootWarning = message
                #else
                    failure = Failure(title: String(appLocalized: "Couldn't Open the Folder"), message: message)
                #endif
            }
        }
    }

    /// 主窗口可能已关闭，由发起操作的窗口显示错误。
    func chooseRoot(_ url: URL) async throws {
        // saveDocument 会让主窗口再次弹出同一错误。
        try await document?.save()
        #if os(iOS)
            // 换库后旧资料库的访问权限就释放了，等待删除的账单要先删掉。
            await commitPendingTrash()?.value
        #endif
        try rootStore.select(url)
        open(url)
    }

    /// 换库时清空位置、搜索和选中项。根目录被移动时不能调用，否则会关掉正在编辑的账单。
    func open(_ url: URL) {
        rootWarning = nil
        openCount += 1
        root = url
        scannedTree = nil
        scanError = nil
        sidebarSelection = .allBills
        searchText = ""
        selectedBill = nil
        startWatching()
    }

    /// 先监听再扫描，避免漏掉扫描期间的变化。监听失败时提示用户，扫描照常进行。
    func startWatching() {
        guard let root else { return }
        stopWatching()
        let changes: AsyncStream<URL>
        do {
            changes = try rootStore.changes(of: root)
        } catch {
            // 外部改动要等下一次扫描才可见。
            fail(String(appLocalized: "Folder Changes Won't Sync"), error)
            changes = AsyncStream { $0.finish() }
        }
        watchTask = Task { [weak self] in
            await self?.rescan()
            // 和开始监听时的根路径比较，不和 self.root 比。否则换库后，旧任务残留的通知会把根目录改回去。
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
    }

    func stopWatching() {
        watchTask?.cancel()
        watchTask = nil
        downloadTask?.cancel()
        downloadTask = nil
    }

    /// 下载完不一定有目录变化通知，所以每轮下载后主动扫描。
    private func downloadMissingItems() {
        guard downloadTask == nil, scannedTree?.notDownloaded.isEmpty == false else { return }
        downloadTask = Task { [weak self] in
            while let missing = self?.scannedTree?.notDownloaded, !missing.isEmpty {
                await Library.download(missing)
                guard !Task.isCancelled else { return }
                await self?.rescan()
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
            }
            self?.downloadTask = nil
        }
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
        let rates = rates
        let previous = scannedRates == rates ? scannedTree : nil
        let result: Result<Folder, any Error>
        do {
            result = .success(try await Self.load(root, rates: rates, reusing: previous))
        } catch {
            result = .failure(error)
        }
        guard generation == scanGeneration, root == self.root else { return }
        switch result {
        case .success(let scanned):
            scannedTree = scanned
            scannedRates = rates
            scanError = nil
            let selected = selectedBill
            pruneSelection()
            // 选中项被上面改过时，didSet 已经排了一次打开。
            if let failedBill, selected == selectedBill, failedBill.path == selectedBill?.path,
                allBills.contains(where: { $0.url.path == failedBill.path && $0.isReadable })
            {
                openSelectedBill(isRetry: true)
            }
            downloadMissingItems()
        case .failure(let error):
            scanError = error.localizedDescription
            // 根目录不可用时清空旧列表，避免继续编辑无法保存的账单。
            // 有未保存修改时留着文档，用户还能拷走内容，不悄悄丢掉。
            if !FileManager.default.fileExists(atPath: root.path) {
                scannedTree = nil
                if document?.hasUnsavedEdits != true { selectedBill = nil }
            }
        }
        // 重新加载可能触发保存和改名。先处理扫描结果，避免旧快照清掉新路径的选中状态。
        do {
            try await document?.reloadFromDisk()
        } catch {
            fail(String(appLocalized: "Couldn't Reload the Bill"), error)
        }
    }

    @concurrent
    private nonisolated static func load(
        _ root: URL, rates: ExchangeRates, reusing previous: Folder?
    ) async throws -> Folder {
        try Library.scan(root, rates: rates, reusing: previous)
    }

    /// 按路径匹配，忽略目录 URL 末尾斜杠的差异。
    private func pruneSelection() {
        if let selected = selectedBill {
            let match = allBills.first { $0.url.path == selected.path }?.url
            // 打开的账单文件没了但还有没存的字时保留选中项，清掉会丢掉这些字。
            let holdsUnsavedEdits =
                match == nil && document?.hasUnsavedEdits == true && document?.currentURL(of: selected) != nil
            if match != selected, !holdsUnsavedEdits { selectedBill = match }
        }
        if case .folder(let url) = sidebarSelection {
            let match = folder(at: url).map { sidebarItem(for: $0.url) } ?? .allBills
            if match != sidebarSelection { sidebarSelection = match }
        }
    }

    // MARK: The open bill

    /// 选中项仍指向当前文档（包括移动或改名后的路径）时，复用这份文档，只更新路径。这样保留光标和撤销历史。
    private func openSelectedBill(isRetry: Bool = false) {
        guard !selectionMatchesDocument() else { return }
        let previous = documentSwitch
        documentSwitch = Task {
            await previous?.value
            await switchDocument(isRetry: isRetry)
        }
    }

    func documentSwitchSettled() async {
        await documentSwitch?.value
    }

    private func selectionMatchesDocument() -> Bool {
        guard let document, let selectedBill, let current = document.currentURL(of: selectedBill) else { return false }
        if current.path == selectedBill.path {
            document.url = selectedBill
        } else {
            // 改名后到下次扫描前，列表仍指向旧路径。
            self.selectedBill = current
        }
        return true
    }

    /// 先读新文档，再保存旧文档，最后同步替换。切换中途 `document` 不会变成 nil，所以分栏和编辑区不会重建。
    private func switchDocument(isRetry: Bool) async {
        guard !selectionMatchesDocument() else { return }
        let previous = document
        let target = selectedBill
        // 读盘前就记下：读盘期间被界面清掉的话，失败后不再重试。
        if !isRetry { failedBill = target }
        var opened: Result<BillDocument, any Error>?
        if let target {
            do {
                opened = .success(try await BillDocument.open(target, precision: precision, rates: rates))
            } catch {
                opened = .failure(error)
            }
            // 读盘期间选中项可能变了。这时放弃本次切换，由排在后面的切换处理新选中项。
            guard selectedBill == target, document === previous, !isRetry || failedBill != nil else { return }
        }
        if let previous {
            do {
                // 保存期间又有输入时再存一次，关掉文档前不能丢字。
                var saved: String
                repeat {
                    saved = previous.text
                    try await previous.save()
                } while previous.text != saved
            } catch {
                guard document === previous else { return }
                // 保存失败时保留原账单，直到用户明确放弃修改。
                unsavedSwitch = UnsavedSwitch(target: selectedBill, message: Self.message(for: error))
                failedBill = nil
                selectedBill = previous.url
                return
            }
            // 保存期间选中项可能变了或回到了这份文档，或者文档已被放弃。
            guard selectedBill == target, document === previous, !selectionMatchesDocument() else { return }
        }
        // 新文档可能复用旧文档的内存地址，导致误判焦点。
        newBillDocument = nil
        galleryDocument = nil
        switch opened {
        case .success(let opened):
            // 读盘期间精度或汇率可能变了，那时还没有文档可以通知。
            if opened.precision != precision { opened.precision = precision }
            if opened.rates != rates { opened.rates = rates }
            opened.onRename = { [weak self] old, new in self?.billDidRename(from: old, to: new) }
            if target == newBillToOpen { newBillDocument = ObjectIdentifier(opened) }
            document = opened
            failedBill = nil
        case .failure(let error):
            document = nil
            // 自动重试失败不弹窗，否则每次扫描都弹一次。
            if !isRetry { fail(String(appLocalized: "Couldn't Open the Bill"), error) }
        case nil:
            document = nil
            failedBill = nil
        }
    }

    func discardUnsavedChanges(andOpen target: URL?) {
        document = nil
        selectedBill = target
    }

    private func billDidRename(from old: URL, to new: URL) {
        relocate(old, to: new)
        // 改名前开始的扫描没有新路径，它的结果会清掉选中项，所以作废。
        scanGeneration += 1
        Task { await rescan() }
    }

    /// 保存失败时返回 false，调用方须保留文档。
    @discardableResult
    func saveDocument() async -> Bool {
        do {
            try await document?.save()
            return true
        } catch {
            reportSaveError(error)
            return false
        }
    }

    func reportSaveError(_ error: any Error) {
        fail(String(appLocalized: "Couldn't Save the Bill"), error)
    }

    func fail(_ title: String, _ error: any Error) {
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

    /// 列表每次刷新、每次点选都会读它。过滤、排序和算标题要遍历整个库，所以输入没变时用上次的结果。
    /// 构造 `key` 时会读取每个输入，所以命中缓存时 Observation 也会记录依赖。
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

    var targetFolder: URL? { selectedFolder ?? root }

    private func isRoot(_ url: URL) -> Bool {
        root?.standardizedFileURL.path == url.standardizedFileURL.path
    }

    /// 根目录对应全部账单，不能成为重命名或移到废纸篓的目标。
    private func sidebarItem(for folder: URL) -> SidebarItem {
        isRoot(folder) ? .allBills : .folder(folder)
    }

    func newBill(in folder: URL? = nil) {
        guard let folder = folder ?? shownSelectedBill?.deletingLastPathComponent() ?? targetFolder else { return }
        perform(String(appLocalized: "Couldn't Create the Bill")) { [self] in
            let bill = try Library.createBill(in: folder, base: String(appLocalized: "Untitled"))
            newBillToOpen = bill
            selectedBill = bill
            await documentSwitchSettled()
            newBillToOpen = nil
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
        Task {
            await documentSwitchSettled()
            // 如果保存失败，模型仍指向原账单。等待期间用户可能又选了别的账单。
            guard let document, document.url.path == bill.path, selectedBill?.path == bill.path else { return }
            galleryDocument = ObjectIdentifier(document)
        }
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

    func newFolder(in folder: URL? = nil) {
        guard let folder = folder ?? targetFolder else { return }
        folderNaming = FolderNaming(
            action: .create(in: folder), suggestedName: String(appLocalized: "Untitled Folder"))
    }

    func beginRename(_ folder: URL) {
        folderNaming = FolderNaming(action: .rename(folder), suggestedName: folder.lastPathComponent)
    }

    @discardableResult
    func commitFolderName(_ name: String, for action: FolderNaming.Action) -> Task<Void, Never> {
        folderNaming = nil
        switch action {
        case .create(let parent):
            return perform(String(appLocalized: "Couldn't Create the Folder")) {
                _ = try Library.createFolder(in: parent, base: name)
            }
        case .rename(let url):
            return perform(String(appLocalized: "Couldn't Rename the Folder"), on: url) { [self] in
                relocate($0, to: try Library.rename($0, to: name))
            }
        }
    }

    func move(_ url: URL, into folder: URL) {
        perform(String(appLocalized: "Couldn't Move"), on: url) { [self] in
            relocate($0, to: try Library.move($0, into: folder))
        }
    }

    @discardableResult
    func trash(_ url: URL) -> Task<Void, Never> {
        perform(String(appLocalized: "Couldn't Delete"), on: url) { [self] _ in
            #if os(iOS)
                // 撤销期内的账单可能就在要删的文件夹里，先删掉它。
                await commitPendingTrash()?.value
            #endif
            // 等待期间账单可能改名，这时再取路径。
            _ = try Library.trash(document?.currentURL(of: url) ?? url)
        }
    }

    #if os(iOS)
        struct PendingTrash: Identifiable {
            let id = UUID()
            /// 用过的所有路径，最后一个是当前路径。文件夹改名后、扫描完成前，列表里仍是旧路径，都要隐藏。
            var urls: [URL]
            var url: URL { urls[urls.count - 1] }
            let title: String
            /// 已开始删除，不能再撤销。
            var isCommitted = false
        }

        /// 删除时先只从列表隐藏，提示条收起后才移到废纸篓。因为 iCloud 的废纸篓在授权文件夹之外，移不回来。
        /// 移到废纸篓后才移出队列，这期间账单不会重新出现在列表里。
        /// 已知限制：等待期间 app 被系统终止，账单不会被删除。
        private var trashQueue: [PendingTrash] = []
        /// 还能撤销的那份，最多一份。
        var pendingTrash: PendingTrash? { trashQueue.first { !$0.isCommitted } }
        private var pendingTrashTask: Task<Void, Never>?
        /// 最近一次提交的删除，提示条到时后可能还没做完。
        @ObservationIgnored private var lastDeletion: Task<Void, Never>?
        @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
        /// 摇一摇撤销删除用，由 `TrashUndoResponder` 交给系统。
        @ObservationIgnored let trashUndoManager = UndoManager()
        /// 摇一摇后，系统的撤销提醒或教学页是否还在屏幕上。
        @ObservationIgnored private var isAskingToUndo: () -> Bool = { false }

        @discardableResult
        func trashBill(_ url: URL, title: String) -> Task<Void, Never> {
            commitPendingTrash()
            return Task { await hideForTrash(url, title: title) }
        }

        private func hideForTrash(_ url: URL, title: String) async {
            // 先保存再取路径：保存可能按标题改名。
            guard await saveDocument() else { return }
            let url = document?.currentURL(of: url) ?? url
            if selectedBill?.path == url.path {
                selectedBill = nil
                await documentSwitchSettled()
            }
            // 关闭时保存失败会留在账单页，这时不删。
            guard selectedBill?.path != url.path else { return }
            // 等待保存期间可能又删了一份，先把它真正删掉，不能被这份覆盖。
            commitPendingTrash()
            trashQueue.append(PendingTrash(urls: [url], title: title))
            trashUndoManager.registerUndo(withTarget: self) { $0.undoTrash() }
            trashUndoManager.setActionName(String(appLocalized: "Delete"))
            // 提示条 5 秒后收起。不播报的话，VoiceOver 用户不知道还能撤销。
            AccessibilityNotification.Announcement(String(appLocalized: "Deleted \"\(title)\"")).post()
            isAskingToUndo = { false }
            startUndoPeriod()
        }

        /// 摇一摇时调用。撤销要等提醒和教学页都关掉才执行，这期间删掉账单，点「撤销」就没有东西可恢复。
        func waitForUndoPrompt(isShown: @escaping () -> Bool) {
            guard pendingTrash != nil else { return }
            isAskingToUndo = isShown
            startUndoPeriod()
        }

        private func startUndoPeriod() {
            pendingTrashTask?.cancel()
            pendingTrashTask = Task { [weak self] in
                repeat {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled else { return }
                } while self?.isAskingToUndo() == true
                self?.commitPendingTrash()
            }
        }

        func undoTrash() {
            pendingTrashTask?.cancel()
            // 由摇一摇撤销调用时，UndoManager 正在弹出这一步，不需要再清空。
            if !trashUndoManager.isUndoing { trashUndoManager.removeAllActions() }
            trashQueue.removeAll { !$0.isCommitted }
        }

        /// 把等待中的账单移到废纸篓。提示条到时、又删除一份或 app 进入后台时调用。
        /// 返回的任务完成时账单已移到废纸篓，进入后台、删除和换库前要等它。
        /// 没有等待中的账单时返回上一次的任务。
        @discardableResult
        func commitPendingTrash() -> Task<Void, Never>? {
            pendingTrashTask?.cancel()
            guard let index = trashQueue.firstIndex(where: { !$0.isCommitted }) else { return lastDeletion }
            // 开始删除后，撤销菜单不能再指向这份账单。
            trashUndoManager.removeAllActions()
            trashQueue[index].isCommitted = true
            let id = trashQueue[index].id
            let deletion = perform(String(appLocalized: "Couldn't Delete")) { [self] in
                // 排队期间所在文件夹可能改名或移动，执行时再取路径。
                guard let pending = trashQueue.first(where: { $0.id == id }) else { return }
                _ = try Library.trash(pending.url)
                // 随后的扫描可能被更新的扫描取代，出队时列表仍是旧的，所以先移除这份账单。
                scannedTree = scannedTree.map { Self.removing(pending.urls, from: $0) }
            }
            lastDeletion = Task {
                await deletion.value
                trashQueue.removeAll { $0.id == id }
            }
            return lastDeletion
        }

        /// 进入后台时系统随时可能挂起 app，申请后台时间把保存和删除做完。
        func finishBeforeSuspending() {
            endBackgroundTask()
            // 时间用完时必须立即结束，否则系统会终止 app。没写完的部分等 app 恢复运行后继续。
            let task = UIApplication.shared.beginBackgroundTask(withName: "Save Bill") { [weak self] in
                self?.endBackgroundTask()
            }
            backgroundTask = task
            let pendingTrash = isAskingToUndo() ? lastDeletion : commitPendingTrash()
            Task {
                await saveDocument()
                await pendingTrash?.value
                // 期间可能又进过一次后台，那次的后台时间由那次结束。
                if backgroundTask == task { endBackgroundTask() }
            }
        }

        private func endBackgroundTask() {
            guard backgroundTask != .invalid else { return }
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }

        private static func removing(_ urls: [URL], from folder: Folder) -> Folder {
            var folder = folder
            folder.bills.removeAll { bill in urls.contains { $0.path == bill.url.path } }
            folder.folders = folder.folders.map { removing(urls, from: $0) }
            return folder
        }
    #endif

    /// 界面上的合计都从这里取，小数位数只由设置决定，调用处不传精度。
    func formatted(_ total: FileTotal) -> String {
        total.formatted(precision: precision)
    }

    func copy(_ total: FileTotal) {
        copy(formatted(total))
    }

    func copy(_ string: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(string, forType: .string)
        #elseif os(iOS)
            UIPasteboard.general.string = string
        #endif
    }

    /// 移动、删除或导出前先等保存完成，确保操作包含最新编辑，在途的写入也不会把移走的账单写回原处。
    @discardableResult
    func perform(_ title: String, _ operation: @escaping () async throws -> Void) -> Task<Void, Never> {
        Task {
            guard await saveDocument() else { return }
            // 操作前开始的扫描，结果会清掉新选中项，所以作废。
            scanGeneration += 1
            do {
                try await operation()
            } catch {
                fail(title, error)
            }
            await rescan()
        }
    }

    /// 菜单或面板打开期间，自动保存可能触发改名。操作时要用保存后的路径。
    @discardableResult
    func perform(_ title: String, on url: URL, _ operation: @escaping (URL) async throws -> Void) -> Task<Void, Never> {
        guard !isRoot(url) else {
            assertionFailure("operating on the library root")
            return Task {}
        }
        return perform(title) { [self] in try await operation(document?.currentURL(of: url) ?? url) }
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
        #if os(iOS)
            for index in trashQueue.indices {
                if let url = moved(trashQueue[index].url) { trashQueue[index].urls.append(url) }
            }
        #endif
    }

    static func message(for error: any Error) -> String {
        switch error {
        case LibraryError.invalidName(let name):
            String(
                appLocalized:
                    "\"\(name)\" isn't a valid name. Avoid leading dots, \"/\" or \":\", and extensions like .app."
            )
        case LibraryError.moveIntoItself:
            String(appLocalized: "A folder can't be moved into itself.")
        case LibraryError.notABill(let name):
            String(appLocalized: "\"\(name)\" isn't a .\(Library.billExtension) file, so it can't be imported.")
        case LibraryError.alreadyInLibrary(let name):
            String(appLocalized: "\"\(name)\" is already in the library.")
        case LibraryError.copyIntoItself(let name):
            String(appLocalized: "\"\(name)\" contains the destination folder.")
        case LibraryError.exportIntoLibrary:
            String(appLocalized: "Choose a folder outside the library to export to.")
        case LibraryError.notDownloaded:
            String(appLocalized: "This bill hasn't been downloaded yet. Check your internet connection and try again.")
        case LibraryError.fileMissing:
            String(appLocalized: "This bill's file was moved or deleted. Copy the text you want to keep.")
        case DirectoryWatcherError.unavailable:
            String(appLocalized: "Can't watch the library folder. External changes won't update automatically.")
        default:
            error.localizedDescription
        }
    }
}
