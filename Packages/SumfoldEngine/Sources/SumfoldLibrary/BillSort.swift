import Foundation
import SumfoldEngine

/// 内容列的排序方式，见 docs/prd.md 3.3。rawValue 存进偏好，改名会让已保存的选择回到默认。
public enum BillSort: String, Sendable, Codable, CaseIterable {
    case modified, created, title, amount

    /// 「默认」对应的排序。
    public static let standard = BillSort.modified

    /// 按日期分组用的日期，也是行上显示的日期。按标题或金额排序时不分组，行上显示编辑日期。
    public func date(of bill: Bill) -> Date {
        self == .created ? bill.created : bill.modified
    }

    /// 只有按日期排序时才能按日期分组，和备忘录一样。
    public var groupsByDate: Bool { self == .modified || self == .created }

    /// - Parameters:
    ///   - reversed: 换成另一个方向：日期变成最旧的排最前，标题变成降序，金额变成从小到大。金额排序里纯数字和没有值的
    ///     账单仍然排在后面，方向只改变各段内部的顺序。
    ///   - currency: 金额排序换算到的显示币种。
    ///   - titles: 行上显示的文字，见 `Bill.listTitles`。不在里面的账单按 `displayTitle`。
    public func sorted(
        _ bills: [Bill], reversed: Bool = false, currency: String, rates: ExchangeRates, titles: [URL: String] = [:]
    ) -> [Bill] {
        // 标题比行上显示的文字，重名行显示文件名就按文件名排，顺序和屏幕上一致。
        // 文字相同时再比文件名，排序结果不依赖输入顺序。
        func compareTitles(_ lhs: Bill, _ rhs: Bill) -> ComparisonResult {
            let left = titles[lhs.url] ?? lhs.displayTitle
            let right = titles[rhs.url] ?? rhs.displayTitle
            let result = left.localizedStandardCompare(right)
            guard result == .orderedSame else { return result }
            return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
        }
        func byTitle(_ lhs: Bill, _ rhs: Bill) -> Bool { compareTitles(lhs, rhs) == .orderedAscending }
        // 默认方向下 lhs 是否排在前面；相等时返回 nil，交给标题升序。
        func first<Value: Comparable>(_ lhs: Value, _ rhs: Value, descending: Bool) -> Bool? {
            guard lhs != rhs else { return nil }
            return (lhs > rhs) == (descending != reversed)
        }
        switch self {
        case .modified, .created:
            return bills.sorted { first(date(of: $0), date(of: $1), descending: true) ?? byTitle($0, $1) }
        case .title:
            return bills.sorted { lhs, rhs in
                let result = compareTitles(lhs, rhs)
                return reversed ? result == .orderedDescending : result == .orderedAscending
            }
        case .amount:
            return bills.map { ($0, $0.amount(in: currency, rates: rates)) }
                .sorted { lhs, rhs in
                    switch (lhs.1, rhs.1) {
                    case (let left?, let right?) where left.isNumber != right.isNumber: !left.isNumber
                    case (let left?, let right?):
                        first(left.value, right.value, descending: true) ?? byTitle(lhs.0, rhs.0)
                    case (.some, nil): true
                    case (nil, .some): false
                    case (nil, nil): byTitle(lhs.0, rhs.0)
                    }
                }
                .map(\.0)
        }
    }
}

/// 一个位置（「全部账单」或某个文件夹）在内容列 `…` 菜单里的设置。nil 表示「默认」。
public struct ListSettings: Sendable, Hashable, Codable {
    public var sort: BillSort?
    /// 换成另一个方向，见 `BillSort.sorted(_:reversed:currency:rates:titles:)`。
    public var reversed = false
    public var groupsByDate: Bool?

    public init(sort: BillSort? = nil, reversed: Bool = false, groupsByDate: Bool? = nil) {
        self.sort = sort
        self.reversed = reversed
        self.groupsByDate = groupsByDate
    }

    public var effectiveSort: BillSort { sort ?? .standard }

    /// 默认开；按标题或金额排序时不分组。
    public var effectiveGroupsByDate: Bool { effectiveSort.groupsByDate && (groupsByDate ?? true) }

    public var isDefault: Bool { self == ListSettings() }
}

/// 按日期分组的组，见 docs/prd.md 3.3。
public enum DateGroup: Sendable, Hashable {
    case today, yesterday, previous7Days, previous30Days
    /// 今年里更早的月份，1 到 12。
    case month(Int)
    case year(Int)

    public init(_ date: Date, now: Date, calendar: Calendar) {
        let days =
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now))
            .day ?? 0
        switch days {
        case ...0: self = .today
        case 1: self = .yesterday
        case 2...7: self = .previous7Days
        case 8...30: self = .previous30Days
        default:
            let year = calendar.component(.year, from: date)
            self =
                year == calendar.component(.year, from: now)
                ? .month(calendar.component(.month, from: date)) : .year(year)
        }
    }

    /// 把已经按日期排好的账单切成连续的组。组的先后跟着排序方向，没有账单的组不出现。
    public static func grouping(
        _ bills: [Bill], by sort: BillSort, now: Date, calendar: Calendar
    ) -> [(group: DateGroup, bills: [Bill])] {
        var groups: [(group: DateGroup, bills: [Bill])] = []
        for bill in bills {
            let group = DateGroup(sort.date(of: bill), now: now, calendar: calendar)
            if groups.last?.group == group {
                groups[groups.count - 1].bills.append(bill)
            } else {
                groups.append((group, [bill]))
            }
        }
        return groups
    }
}

extension Library {
    /// 每个位置的设置按文件夹相对资料库根目录的路径存进偏好。文件夹 `old` 改名或移动成 `new` 后，
    /// 它自己和子孙文件夹的键换成新路径，设置保留在新路径下；新路径上原有的键被覆盖。
    public static func relocatingKeys<Value>(
        _ values: [String: Value], from old: String, to new: String
    ) -> [String:
        Value]
    {
        var result = values
        var moved: [String: Value] = [:]
        for (key, value) in values {
            guard let relocated = relocatedPath(key, from: old, to: new) else { continue }
            result[key] = nil
            moved[relocated] = value
        }
        return result.merging(moved) { $1 }
    }
}

extension Bill {
    /// 返回金额排序的键。带币种的合计换算成 `currency`；纯数字不带币种，标记后排在所有金额之后，不和金额混比。
    fileprivate func amount(in currency: String, rates: ExchangeRates) -> (isNumber: Bool, value: Decimal)? {
        switch total?.kind {
        case .number: total.map { (true, $0.value) }
        case .currency(let code):
            total.flatMap { rates.convert($0.value, from: code, to: currency) }.map { (false, $0) }
        case nil: nil
        }
    }

    /// 搜索：标题或正文含有 `query`，不区分大小写和变音符号。空白的查询不匹配任何账单。
    public func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return false }
        return displayTitle.localizedStandardContains(query) || text.localizedStandardContains(query)
    }
}
