import Foundation
import Observation
import SumfoldCore

/// 读取时会统一换行和空格。只有用户编辑后才写盘，保留未编辑文件的原始字节。
/// 读写都在主 actor 之外进行。因为文件在 iCloud 上时，协调可能要等下载或等别的进程写完。
@MainActor
@Observable
public final class BillDocument {
    /// 资料库负责更新移动后的路径，文档负责更新随标题改名后的路径。
    public var url: URL
    public private(set) var text: String
    public private(set) var evaluation: Evaluation
    /// 只在从磁盘重新加载文本时递增，避免编辑器重置用户的输入。
    public private(set) var reloadCount = 0

    public var precision: Int {
        didSet { evaluation = evaluate(text) }
    }

    public var rates: ExchangeRates {
        didSet { evaluation = evaluate(text) }
    }

    /// 改名后通知资料库更新选中项，避免下次扫描时关闭文档。
    @ObservationIgnored public var onRename: ((_ old: URL, _ new: URL) -> Void)?

    /// 输入法组字期间由编辑区设为 true。这时换掉文本会打断输入，重载推迟到组字结束。
    /// 编辑区要先调用 `edit` 提交组字结果，再设回 false。
    @ObservationIgnored public var isComposing = false {
        didSet {
            guard !isComposing, needsReload else { return }
            needsReload = false
            // 有没存的修改时交给自动保存去写。这里只换文本，不写盘，所以没有要报告的错误。
            Task { try? await reload(savingEdits: false) }
        }
    }

    /// 保存前调用，让编辑区把组字中的字母提交给文档。没提交的字母只在编辑区里，换账单或退出时会丢。
    @ObservationIgnored public var commitComposition: (() -> Void)?

    private var needsReload = false
    private var savedText: String
    private var autosaveTask: Task<Void, Never>?
    /// 保存、改名和重载按顺序执行。文件协调只让同一文件的单次读写排队。
    /// 一次保存却分比较、写入、改名三步，回到主 actor 后还要更新 `savedText` 和路径。
    /// 重载如果插在这些步骤之间，会用旧文本覆盖编辑器。
    private var lastOperation: Task<Void, Never>?
    private var isFailingToSave = false
    /// 只保留上一次路径。若菜单打开期间需要支持多次改名，须记录更早的路径。
    private var renamedFrom: URL?

    public static func open(_ url: URL, precision: Int, rates: ExchangeRates) async throws -> BillDocument {
        BillDocument(url: url, text: try await read(url), precision: precision, rates: rates)
    }

    private init(url: URL, text: String, precision: Int, rates: ExchangeRates) {
        self.url = url
        self.precision = precision
        self.rates = rates
        self.text = text
        savedText = text
        evaluation = Calculator.evaluate(text, precision: precision, rates: rates)
    }

    private func evaluate(_ text: String) -> Evaluation {
        Calculator.evaluate(text, precision: precision, rates: rates)
    }

    public var hasUnsavedEdits: Bool { !text.utf16.elementsEqual(savedText.utf16) }

    public var displayTitle: String {
        let title = BillText.title(of: text)
        return title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
    }

    /// 停止输入半秒后自动保存。连续保存失败时只在第一次调用 `onError`。
    /// 每次编辑都在主 actor 上重算整份账单。若长账单导致输入卡顿，需把计算移出主 actor。
    public func edit(_ text: String, onError: @escaping (any Error) -> Void) {
        // Swift 认为规范等价的字符串相等，但两者的 UTF-16 长度可能不同，影响高亮偏移。
        guard !text.utf16.elementsEqual(self.text.utf16) else { return }
        self.text = text
        evaluation = evaluate(text)
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            do {
                try await enqueue { try await self.write() }
            } catch {
                if !isFailingToSave { onError(error) }
                isFailingToSave = true
            }
        }
    }

    /// 返回时，此前排队的保存、改名和重载都已完成。
    /// 有没存的修改而文件已删除或移走时抛 `LibraryError.fileMissing`，不重建文件。
    /// 下载超时、无法确认文件是否存在或写入失败时也抛错。抛错时调用方须保留未保存的文本。
    public func save() async throws {
        if isComposing { commitComposition?() }
        autosaveTask?.cancel()
        try await enqueue { [self] in try await write() }
    }

    /// 接受当前路径或最近一次改名前的路径。旧路径已有其他文件时返回 nil。
    public func currentURL(of url: URL) -> URL? {
        if url.path == self.url.path { return self.url }
        guard url.path == renamedFrom?.path, !FileManager.default.fileExists(atPath: url.path) else { return nil }
        return self.url
    }

    /// 磁盘和编辑器都有修改时，优先保存编辑器中的文本。
    public func reloadFromDisk() async throws {
        try await reload(savingEdits: true)
    }

    private func reload(savingEdits: Bool) async throws {
        try await enqueue { [self] in
            let url = self.url
            // 读取失败时保留当前文本，等重新扫描后再处理选中项。读盘期间文档被移走时，等下次扫描再读。
            guard let disk = try? await Self.read(url), url == self.url, !disk.utf16.elementsEqual(savedText.utf16)
            else { return }
            // 读盘期间用户可能又输入了，所以在读完之后判断。
            if hasUnsavedEdits {
                if savingEdits { try await write() }
            } else if isComposing {
                needsReload = true
            } else {
                text = disk
                savedText = disk
                evaluation = evaluate(disk)
                reloadCount += 1
            }
        }
    }

    /// 排在前一个操作之后执行。调用方被取消时操作照常完成，不会丢下写了一半的文件。
    private func enqueue(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        let previous = lastOperation
        let task = Task {
            await previous?.value
            try await operation()
        }
        lastOperation = Task { _ = await task.result }
        try await task.value
    }

    /// 只能在 `enqueue` 的操作里调用。写出的是开始时的快照，写盘期间的输入留给下一次保存。
    private func write() async throws {
        guard hasUnsavedEdits else { return }
        let snapshot = text
        let title = BillText.title(of: snapshot)
        var old = url
        let saved: URL
        do {
            saved = try await Self.write(snapshot, to: old, title: title)
        } catch _ where url != old {
            // 资料库移动账单时写盘可能正好撞上，按它给的新路径再写一次。
            old = url
            saved = try await Self.write(snapshot, to: old, title: title)
        }
        savedText = snapshot
        isFailingToSave = false
        // 写盘期间资料库可能已把文档移到别处。这时保留资料库给的路径，忽略本次改名结果，等下次扫描纠正。
        guard saved != old, url == old else { return }
        url = saved
        renamedFrom = old
        onRename?(old, saved)
    }

    @concurrent
    private nonisolated static func read(_ url: URL) async throws -> String {
        // `Library.read` 不会超时。切换账单要排队，断网时一份打不开会让后面的也打不开。
        if Library.isDataless(url) { try await Library.download(url) }
        return try Library.read(url)
    }

    /// 文件已删除或移走时抛 `fileMissing`。内容已保存后改名失败只影响文件名，返回原路径。
    @concurrent
    private nonisolated static func write(_ text: String, to url: URL, title: String) async throws -> URL {
        // 和 `read` 一样，协调读写不会超时，未下载的账单要先限时下载。
        if Library.isDataless(url) { try await Library.download(url) }
        guard try exists(url) else { throw LibraryError.fileMissing }
        try Library.save(text, to: url)
        return (try? Library.renameToTitle(url, title: title)) ?? url
    }

    /// `fileExists` 无法区分文件缺失和权限不足。
    private nonisolated static func exists(_ url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
    }
}
