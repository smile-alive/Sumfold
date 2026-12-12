import Foundation
import SumfoldEngine

public struct Bill: Sendable, Hashable, Identifiable {
    public var url: URL
    /// 首行去掉开头的 `# `，规则以引擎的标题规则为准。
    public var title: String
    /// 标题行之后第一个有内容的行，已去掉首尾空白。
    public var preview: String
    public var created: Date
    public var modified: Date
    /// 没有任何一行有结果，或文件读不出来时为 nil。
    public var total: FileTotal?
    /// 文件读不出来或不是 UTF-8 时为 false。这样的账单仍然列出，但所在文件夹的合计为 nil。
    public var isReadable: Bool

    public var id: URL { url }

    /// 新建的账单还没有第一行，列表和名称排序都退回文件名。
    public var displayTitle: String {
        title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
    }

    /// 内容列每行显示的标题（docs/prd.md 3 的内容列）。同一个列表里有几张账单 `displayTitle` 相同时，这几行改显示文件名
    /// （不带扩展名），否则分不出哪张是哪张；不重名的照旧显示 `displayTitle`。
    ///
    /// - Parameter bills: 当前列表显示的全部账单，包括各分组。
    /// - Returns: 账单 `url` -> 要显示的文字，含 `bills` 里的每一张。
    public static func listTitles(_ bills: [Bill]) -> [URL: String] {
        let counts = Dictionary(bills.map { ($0.displayTitle, 1) }, uniquingKeysWith: +)
        return Dictionary(
            bills.map { bill in
                let title = bill.displayTitle
                let fileName = bill.url.deletingPathExtension().lastPathComponent
                return (bill.url, counts[title, default: 0] > 1 ? fileName : title)
            },
            uniquingKeysWith: { first, _ in first })
    }
}

public struct Folder: Sendable, Hashable, Identifiable {
    public var url: URL
    public var name: String
    /// 按名称排序，顺序同 Finder。
    public var folders: [Folder]
    /// 按文件名排序，顺序同 Finder。
    public var bills: [Bill]
    /// 列不出内容时为 false：文件夹仍然列出，但没有子项，它和上层文件夹的合计为 nil。
    public var isReadable: Bool

    public var id: URL { url }
}

/// 磁盘上的资料库：根目录下的文件夹是 Sumfold 的文件夹，扩展名为 `billExtension` 的文件是账单（docs/prd.md 4）。
public enum Library {
    /// 账单扩展名只在这里定义。
    public static let billExtension = "sumfold"

    /// 读取 `root` 下的整棵树并计算每张账单。同步执行且不碰共享状态，应放到主 actor 之外调用。
    ///
    /// 跳过隐藏项、package 和符号链接。链接不跟进，以免形成环；也不列为账单，因为原子保存会把链接换成副本，
    /// 链接指向的文件反而没被改到。
    ///
    /// - Parameters:
    ///   - precision: 合计 `result` 的小数位数，同 `Calculator.evaluate`。
    ///   - rates: 账单内换算用的汇率。
    ///   - symbolPosition: 合计 `result` 的货币符号位置，同 `Calculator.evaluate`。
    /// - Throws: `root` 自己列不出来。子文件夹列不出来时不抛错，只把它标成 `isReadable == false`，
    ///   一个没权限的子目录不该让整个资料库打不开。
    public static func scan(
        _ root: URL, precision: Int, rates: ExchangeRates, symbolPosition: CurrencySymbolPosition = .before
    ) throws -> Folder {
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .creationDateKey, .contentModificationDateKey,
        ]
        let items = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
        var folders: [Folder] = []
        var bills: [Bill] = []
        for item in items {
            // 列目录之后被删掉的项读不到属性，跳过即可，下一次 watcher 事件会重新扫描。
            guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if values.isPackage != true {
                    folders.append(
                        (try? scan(item, precision: precision, rates: rates, symbolPosition: symbolPosition))
                            ?? Folder(
                                url: item, name: item.lastPathComponent, folders: [], bills: [], isReadable: false))
                }
            } else if item.pathExtension == billExtension {
                bills.append(
                    bill(
                        at: item, created: values.creationDate ?? .distantPast,
                        modified: values.contentModificationDate ?? .distantPast, precision: precision, rates: rates,
                        symbolPosition: symbolPosition))
            }
        }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        bills.sort { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
        return Folder(url: root, name: root.lastPathComponent, folders: folders, bills: bills, isReadable: true)
    }

    private static func bill(
        at url: URL, created: Date, modified: Date, precision: Int, rates: ExchangeRates,
        symbolPosition: CurrencySymbolPosition
    ) -> Bill {
        // 列目录之后文件被删掉，或文件不是 UTF-8，都保留在列表里但没有合计；前一种情况由下一次 watcher 事件重新扫描。
        guard let text = try? read(url) else {
            return Bill(
                url: url, title: url.deletingPathExtension().lastPathComponent, preview: "", created: created,
                modified: modified, total: nil, isReadable: false)
        }
        let preview = text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return Bill(
            url: url, title: BillText.title(of: text), preview: preview ?? "", created: created, modified: modified,
            total: Calculator.evaluate(text, precision: precision, rates: rates, symbolPosition: symbolPosition).total,
            isReadable: true)
    }
}
