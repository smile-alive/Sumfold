import Foundation
import SumfoldEngine

/// 内容列的组内排序，见 docs/prd.md 3.3。rawValue 存进偏好，改名会让已保存的选择回到默认。
public enum BillSort: String, Sendable, CaseIterable {
    case name, amount, created, modified, manual

    /// - Parameters:
    ///   - currency: 金额排序换算到的显示币种。
    ///   - manualOrders: 文件夹 `path` 到 `.sumfold-order` 里文件名列表的映射，见 `Library.manualOrder(in:)`。
    ///   - titles: 行上显示的文字，见 `Bill.listTitles`。要对整个列表算，不能只对 `bills` 这一组算；
    ///     不在里面的账单按 `displayTitle`。
    /// - Returns: 手动排序时，各个磁盘文件夹的账单按它们在 `bills` 里首次出现的顺序成段排列，每段按该文件夹自己的顺序。
    public func sorted(
        _ bills: [Bill], currency: String, rates: ExchangeRates, manualOrders: [String: [String]] = [:],
        titles: [URL: String] = [:]
    ) -> [Bill] {
        // 名称比行上显示的文字，重名行显示文件名就按文件名排，顺序和屏幕上一致。
        // 文字相同时再比文件名，排序结果不依赖输入顺序。
        func byName(_ lhs: Bill, _ rhs: Bill) -> Bool {
            let left = titles[lhs.url] ?? lhs.displayTitle
            let right = titles[rhs.url] ?? rhs.displayTitle
            switch left.localizedStandardCompare(right) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame:
                return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
                    == .orderedAscending
            }
        }
        switch self {
        case .name:
            return bills.sorted(by: byName)
        case .amount:
            return bills.map { ($0, $0.amount(in: currency, rates: rates)) }
                .sorted { lhs, rhs in
                    switch (lhs.1, rhs.1) {
                    case (let left?, let right?) where left.isNumber != right.isNumber: !left.isNumber
                    case (let left?, let right?) where left.value != right.value: left.value > right.value
                    case (.some, nil): true
                    case (nil, .some): false
                    default: byName(lhs.0, rhs.0)
                    }
                }
                .map(\.0)
        case .created:
            return bills.sorted { $0.created != $1.created ? $0.created > $1.created : byName($0, $1) }
        case .modified:
            return bills.sorted { $0.modified != $1.modified ? $0.modified > $1.modified : byName($0, $1) }
        case .manual:
            var folders: [String] = []
            var billsByFolder: [String: [Bill]] = [:]
            for bill in bills {
                let folder = bill.url.deletingLastPathComponent().path
                if billsByFolder[folder] == nil { folders.append(folder) }
                billsByFolder[folder, default: []].append(bill)
            }
            return folders.flatMap { folder in
                let rank = Dictionary(
                    (manualOrders[folder] ?? []).enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                return (billsByFolder[folder] ?? []).sorted { lhs, rhs in
                    switch (rank[lhs.url.lastPathComponent], rank[rhs.url.lastPathComponent]) {
                    case (let left?, let right?): left < right
                    case (.some, nil): true
                    case (nil, .some): false
                    case (nil, nil): byName(lhs, rhs)
                    }
                }
            }
        }
    }

    /// 每个位置的排序方式按文件夹相对资料库根目录的路径存进偏好。文件夹 `old` 改名或移动成 `new` 后，
    /// 它自己和子孙文件夹的键换成新路径，排序方式保留在新路径下；新路径上原有的键被覆盖。
    ///
    /// - Parameter sorts: 相对路径到 `rawValue` 的映射。
    public static func relocatingKeys(_ sorts: [String: String], from old: String, to new: String) -> [String: String] {
        var result = sorts
        var moved: [String: String] = [:]
        for (key, value) in sorts {
            guard let relocated = Library.relocatedPath(key, from: old, to: new) else { continue }
            result[key] = nil
            moved[relocated] = value
        }
        return result.merging(moved) { $1 }
    }
}

extension Bill {
    /// 返回金额排序的键。带币种的合计换算成 `currency`；纯数字不带币种，标记后排在所有金额之后，
    /// 和文件夹合计一样不和金额混比，见 docs/prd.md 4.1。
    fileprivate func amount(in currency: String, rates: ExchangeRates) -> (isNumber: Bool, value: Decimal)? {
        switch total?.kind {
        case .number: total.map { (true, $0.value) }
        case .currency(let code):
            total.flatMap { rates.convert($0.value, from: code, to: currency) }.map { (false, $0) }
        case nil: nil
        }
    }
}

extension Library {
    public static let manualOrderFileName = ".sumfold-order"

    /// 读取 `folder` 里的 `.sumfold-order`，格式为每行一个文件名，UTF-8 编码，LF 换行。
    ///
    /// - Returns: 没有这个文件时为空，这是常态；读不出来时也为空，按名称排，下次拖动会重写它。
    public static func manualOrder(in folder: URL) -> [String] {
        guard let data = try? Data(contentsOf: folder.appending(path: manualOrderFileName)),
            let text = String(data: data, encoding: .utf8)
        else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    /// 一个分组拖动前后的顺序里，哪些磁盘文件夹内部的顺序变了。跨文件夹拖动不改变任何文件夹内部的顺序，结果为空，
    /// 所以什么都不写，松手后弹回原位。
    ///
    /// - Returns: 文件夹 `path` 到新文件名顺序的映射，即需要写入 `.sumfold-order` 的文件夹。
    public static func manualOrderChanges(from old: [Bill], to new: [Bill]) -> [String: [String]] {
        func names(_ bills: [Bill]) -> [String: [String]] {
            Dictionary(grouping: bills) { $0.url.deletingLastPathComponent().path }
                .mapValues { $0.map(\.url.lastPathComponent) }
        }
        let before = names(old)
        return names(new).filter { before[$0.key] != $0.value }
    }

    /// 只在用户选了「手动」并拖动之后调用，见 docs/prd.md 3.3。内容没变时不写文件。
    ///
    /// - Parameter names: `folder` 里带扩展名的账单文件名，按显示顺序排列。
    public static func saveManualOrder(_ names: [String], in folder: URL) throws {
        try save(names.map { $0 + "\n" }.joined(), to: folder.appending(path: manualOrderFileName))
    }
}
