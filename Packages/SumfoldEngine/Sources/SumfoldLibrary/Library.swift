import Foundation
import SumfoldEngine

public struct Bill: Sendable, Hashable, Identifiable {
    public var url: URL
    public var title: String
    /// 首行之后的第一个非空行，已去掉首尾空白。
    public var preview: String
    public var text: String
    public var created: Date
    public var modified: Date
    /// 文件字节数，和 `modified` 一起判断文件有没有变过。
    public var size: Int
    /// 文件不可读、计算失败或没有可累加的行时为 nil。
    public var total: FileTotal?
    /// 读取失败的账单仍保留在列表中。
    public var isReadable: Bool
    public var isDownloaded = true

    public var id: URL { url }

    public var displayTitle: String {
        title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
    }

    /// 传入整个列表的账单，跨日期分组检查重名。重名时显示不带扩展名的文件名。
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
    public var folders: [Folder]
    public var bills: [Bill]
    /// 无法列出内容的目录仍显示在侧栏，子项为空。
    public var isReadable: Bool
    public var isDownloaded = true

    public var id: URL { url }

    public var notDownloaded: [URL] {
        (isDownloaded ? [] : [url]) + bills.filter { !$0.isDownloaded }.map(\.url) + folders.flatMap(\.notDownloaded)
    }
}

public enum Library {
    public static let billExtension = "sumfold"

    /// 同步扫描整棵目录树并计算合计，需在主 actor 之外调用。
    /// 跳过隐藏项、文件包和符号链接，避免循环遍历或在保存时替换链接。
    /// 根目录不可读时抛错。子目录不可读时只标记 `isReadable` 为 false。
    /// 没下载到本机的账单和子目录不读取，否则断网时一份账单会卡住整个列表。
    /// 传入上一次的结果时，修改时间和大小都没变的账单直接沿用，不再读取和计算。
    /// 合计取决于汇率，所以 `previous` 必须是用同一份 `rates` 扫描出来的。
    public static func scan(_ root: URL, rates: ExchangeRates, reusing previous: Folder? = nil) throws -> Folder {
        try scan(root, rates: rates, reusing: previous, isDataless: isDataless)
    }

    /// 测试造不出没下载的文件，所以由它们传入 `isDataless`。
    package static func scan(
        _ root: URL, rates: ExchangeRates, reusing previous: Folder? = nil, isDataless: (URL) -> Bool
    ) throws -> Folder {
        var known: [URL: Bill] = [:]
        if let previous { collectBills(in: previous, into: &known) }
        return try scan(root, rates: rates, known: known, isDataless: isDataless)
    }

    private static func collectBills(in folder: Folder, into known: inout [URL: Bill]) {
        // 读取失败的账单不沿用：恢复权限不会改变修改时间。
        for bill in folder.bills where bill.isReadable { known[bill.url] = bill }
        for child in folder.folders { collectBills(in: child, into: &known) }
    }

    private static func scan(
        _ root: URL, rates: ExchangeRates, known: [URL: Bill], isDataless: (URL) -> Bool
    ) throws -> Folder {
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .creationDateKey, .contentModificationDateKey,
            .fileSizeKey,
        ]
        let items = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
        var folders: [Folder] = []
        var bills: [Bill] = []
        for listed in items {
            // 列出目录后文件可能已被删除，下一次扫描会更新列表。
            guard let values = try? listed.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { continue }
            // 列出的路径会展开上层的符号链接，例如 iOS 的 /var 变成 /private/var。
            // 沿用根目录的写法，否则和新建、改名得到的路径对不上。
            let item = root.appending(
                path: listed.lastPathComponent, directoryHint: values.isDirectory == true ? .isDirectory : .notDirectory
            )
            if values.isDirectory == true {
                if values.isPackage != true {
                    let isDownloaded = !isDataless(item)
                    let folder =
                        isDownloaded ? try? scan(item, rates: rates, known: known, isDataless: isDataless) : nil
                    folders.append(
                        folder
                            ?? Folder(
                                url: item, name: item.lastPathComponent, folders: [], bills: [], isReadable: false,
                                isDownloaded: isDownloaded))
                }
            } else if item.pathExtension == billExtension {
                let created = values.creationDate ?? .distantPast
                // 读不到修改时间或大小时无法判断文件变没变，每次都重新读取。
                if let modified = values.contentModificationDate, let size = values.fileSize, var bill = known[item],
                    bill.modified == modified, bill.size == size
                {
                    bill.created = created
                    bills.append(bill)
                } else {
                    bills.append(
                        bill(
                            at: item, created: created, modified: values.contentModificationDate ?? .distantPast,
                            size: values.fileSize ?? 0, rates: rates, isDownloaded: !isDataless(item)))
                }
            }
        }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        bills.sort { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
        return Folder(url: root, name: root.lastPathComponent, folders: folders, bills: bills, isReadable: true)
    }

    private static func bill(
        at url: URL, created: Date, modified: Date, size: Int, rates: ExchangeRates, isDownloaded: Bool
    ) -> Bill {
        // 扫描不走文件协调，因为每份账单都协调会让扫描慢三倍多。
        // 扫描读到写了一半的文件时，监听会在写完后再触发一次扫描。打开账单时 `read` 仍会协调。
        guard isDownloaded, let text = try? decode(Data(contentsOf: url), from: url) else {
            return Bill(
                url: url, title: url.deletingPathExtension().lastPathComponent, preview: "", text: "",
                created: created, modified: modified, size: size, total: nil, isReadable: false,
                isDownloaded: isDownloaded)
        }
        let preview = text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return Bill(
            url: url, title: BillText.title(of: text), preview: preview ?? "", text: text, created: created,
            modified: modified, size: size,
            total: Calculator.evaluate(text, rates: rates).total.fileTotal,
            isReadable: true)
    }
}
