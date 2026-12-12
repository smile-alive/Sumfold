import Foundation
import Observation
import SumfoldEngine

/// 编辑器中打开的账单：文本、文本的计算结果，以及写回文件的自动保存。
///
/// 只在用户编辑后才写盘：`text` 初始等于 `savedText`，两者相同时 save 什么都不做。`Library.read` 会统一换行和空格，
/// 编辑器文本可能和文件内容不同，所以只打开不编辑时，文件字节保持不变。
@MainActor
@Observable
public final class BillDocument {
    /// 应用内移动、文件夹改名后由资料库模型更新；保存后文件名跟着标题改时由文档自己更新。
    public var url: URL
    public private(set) var text: String
    public private(set) var evaluation: Evaluation
    /// 文本从磁盘重新载入时加一，编辑器据此重新加载；用户编辑不改变它。
    public private(set) var reloadCount = 0

    public var precision: Int {
        didSet { evaluation = evaluate(text) }
    }

    /// 实时汇率刷新后由资料库模型换上。
    public var rates: ExchangeRates {
        didSet { evaluation = evaluate(text) }
    }

    public var symbolPosition: CurrencySymbolPosition {
        didSet { evaluation = evaluate(text) }
    }

    /// 保存后文件名跟着首行标题改了时调用，参数是改名前后的 URL。资料库模型据此更新选中项，
    /// 否则下一次扫描找不到旧路径，会关掉这个文档。
    @ObservationIgnored public var onRename: ((_ old: URL, _ new: URL) -> Void)?

    /// 磁盘上内容对应的编辑器文本，取自最近一次读取或写入。
    private var savedText: String
    private var saveTask: Task<Void, Never>?
    /// 自动保存失败并报告过，之后成功保存前不再报告。
    private var isFailingToSave = false
    /// 最近一次跟着标题改名前的路径，见 `currentURL(of:)`。
    /// shortcut: 只记最近一次改名，菜单打开期间连续改名两次时更早的路径认不出来；出现这种情况再改成记全部旧路径。
    private var renamedFrom: URL?

    /// - Throws: 文件读不出来或不是 UTF-8，同 `Library.read`。
    public init(
        url: URL, precision: Int, rates: ExchangeRates, symbolPosition: CurrencySymbolPosition = .before
    ) throws {
        self.url = url
        self.precision = precision
        self.rates = rates
        self.symbolPosition = symbolPosition
        let text = try Library.read(url)
        self.text = text
        savedText = text
        evaluation = Calculator.evaluate(text, precision: precision, rates: rates, symbolPosition: symbolPosition)
    }

    private func evaluate(_ text: String) -> Evaluation {
        Calculator.evaluate(text, precision: precision, rates: rates, symbolPosition: symbolPosition)
    }

    public var hasUnsavedEdits: Bool { text != savedText }

    public var displayTitle: String {
        let title = BillText.title(of: text)
        return title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
    }

    /// 换上编辑后的文本，停顿半秒后自动保存。
    ///
    /// shortcut: 在主 actor 上整段重新计算，release 下 1000 行约 2.3 ms，账单长到输入卡顿时，把计算移出主 actor，
    /// 或改成增量计算（见 `Calculator.evaluate`）。
    ///
    /// - Parameter onError: 自动保存失败时调用。连续失败只调用一次：每次停顿都弹同一个错误会打断输入，
    ///   保存成功后再失败才会再次调用。
    public func edit(_ text: String, onError: @escaping (any Error) -> Void) {
        guard text != self.text else { return }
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

    /// 立即写入未保存的编辑，成功后让文件名跟着首行标题走。没有未保存编辑或文件已不存在时什么都不做：
    /// 原子写入会把已删除或已移走的账单写回来，所以删除、移走前最后半秒内的编辑会丢失。
    public func save() throws {
        saveTask?.cancel()
        guard hasUnsavedEdits, FileManager.default.fileExists(atPath: url.path) else { return }
        try Library.save(text, to: url)
        savedText = text
        isFailingToSave = false
        renameToTitle()
    }

    /// 只在保存成功后改名，扫描资料库时不批量改名。改名失败只是文件名没变，内容已经存好，
    /// 所以不报错，不打断输入。
    private func renameToTitle() {
        let old = url
        guard let renamed = try? Library.renameToTitle(old, title: BillText.title(of: text)), renamed != old else {
            return
        }
        url = renamed
        renamedFrom = old
        onRename?(old, renamed)
    }

    /// 菜单和面板在打开时记下账单的 URL，等用户选完，自动保存可能已经让账单跟着标题改了名。
    /// - Returns: `url` 是这个文档现在或最近一次改名前的路径时，返回现在的路径；旧路径上又有了文件时不算。
    public func currentURL(of url: URL) -> URL? {
        if url.path == self.url.path { return self.url }
        guard url.path == renamedFrom?.path, !FileManager.default.fileExists(atPath: url.path) else { return nil }
        return self.url
    }

    /// 接收应用外的改动，例如同步工具写入的内容。
    ///
    /// 后写者胜：文件和编辑器都改过时，用编辑器文本覆盖文件。用户正看着编辑器，而计算器笔记没有合理的合并方式。
    public func reloadFromDisk() throws {
        // 文件已不存在或读不出来：保留当前文本，选中项随重新扫描处理。
        guard let disk = try? Library.read(url), disk != savedText else { return }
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
