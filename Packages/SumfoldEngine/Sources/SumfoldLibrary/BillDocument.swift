import Foundation
import Observation
import SumfoldEngine

/// 读取时会统一换行和空格。只有用户编辑后才写盘，保留未编辑文件的原始字节。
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

    private var savedText: String
    private var saveTask: Task<Void, Never>?
    private var isFailingToSave = false
    /// 只保留上一次路径。若菜单打开期间需要支持多次改名，须记录更早的路径。
    private var renamedFrom: URL?

    public init(url: URL, precision: Int, rates: ExchangeRates) throws {
        self.url = url
        self.precision = precision
        self.rates = rates
        let text = try Library.read(url)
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
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            do {
                try save()
            } catch {
                if !isFailingToSave { onError(error) }
                isFailingToSave = true
            }
        }
    }

    /// 文件已删除或移走时不重建，最后一次保存后的修改可能丢失。
    /// 无法确认文件是否存在或写入失败时抛错，调用方须保留未保存的文本。
    public func save() throws {
        saveTask?.cancel()
        guard hasUnsavedEdits, try Self.exists(url) else { return }
        try Library.save(text, to: url)
        savedText = text
        isFailingToSave = false
        renameToTitle()
    }

    /// `fileExists` 无法区分文件缺失和权限不足。
    private static func exists(_ url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
    }

    /// 内容已保存，改名失败只影响文件名，无需打断输入。
    private func renameToTitle() {
        let old = url
        guard let renamed = try? Library.renameToTitle(old, title: BillText.title(of: text)), renamed != old else {
            return
        }
        url = renamed
        renamedFrom = old
        onRename?(old, renamed)
    }

    /// 接受当前路径或最近一次改名前的路径。旧路径已有其他文件时返回 nil。
    public func currentURL(of url: URL) -> URL? {
        if url.path == self.url.path { return self.url }
        guard url.path == renamedFrom?.path, !FileManager.default.fileExists(atPath: url.path) else { return nil }
        return self.url
    }

    /// 磁盘和编辑器都有修改时，优先保存编辑器中的文本。
    public func reloadFromDisk() throws {
        // 读取失败时保留当前文本，等重新扫描后再处理选中项。
        guard let disk = try? Library.read(url), !disk.utf16.elementsEqual(savedText.utf16) else { return }
        if hasUnsavedEdits {
            try save()
        } else {
            text = disk
            savedText = disk
            evaluation = evaluate(disk)
            reloadCount += 1
        }
    }
}
