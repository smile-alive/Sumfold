import Foundation
import SumfoldEngine

/// 偏好中保存的是 rawValue。改名会重置用户的排序设置。
public enum BillSort: String, Sendable, Codable, CaseIterable {
    case modified, created, title, amount

    public static let standard = BillSort.modified

    /// 按标题或金额排序时，列表仍显示编辑日期。
    public func date(of bill: Bill) -> Date {
        self == .created ? bill.created : bill.modified
    }

    public var groupsByDate: Bool { self == .modified || self == .created }

    /// 标题按列表显示的文字排序。金额统一换算为 `currency`。
    /// 金额排序反转时，只改变金额和纯数字各自的顺序，无值账单始终排在最后。
    public func sorted(
        _ bills: [Bill], reversed: Bool = false, currency: String, rates: ExchangeRates, titles: [URL: String] = [:]
    ) -> [Bill] {
        func compareTitles(_ lhs: Bill, _ rhs: Bill) -> ComparisonResult {
            let left = titles[lhs.url] ?? lhs.displayTitle
            let right = titles[rhs.url] ?? rhs.displayTitle
            let result = left.localizedStandardCompare(right)
            guard result == .orderedSame else { return result }
            return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
        }
        func byTitle(_ lhs: Bill, _ rhs: Bill) -> Bool { compareTitles(lhs, rhs) == .orderedAscending }
        // 相等时返回 nil，由调用方按标题升序排列。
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

/// 每个文件夹和全部账单各存一份设置，nil 表示使用默认值。
public struct ListSettings: Sendable, Hashable, Codable {
    public var sort: BillSort?
    public var reversed = false
    public var groupsByDate: Bool?

    public init(sort: BillSort? = nil, reversed: Bool = false, groupsByDate: Bool? = nil) {
        self.sort = sort
        self.reversed = reversed
        self.groupsByDate = groupsByDate
    }

    public var effectiveSort: BillSort { sort ?? .standard }

    public var effectiveGroupsByDate: Bool { effectiveSort.groupsByDate && (groupsByDate ?? true) }

    public var isDefault: Bool { self == ListSettings() }
}

public enum DateGroup: Sendable, Hashable {
    case today, yesterday, previous7Days, previous30Days
    /// 当年月份，从 1 开始。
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

    /// 输入须已按 `sort` 对应的日期排序。分组保留输入顺序。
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
    /// 移动文件夹时同步迁移子目录的设置，源路径的设置优先。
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
    fileprivate func amount(in currency: String, rates: ExchangeRates) -> (isNumber: Bool, value: Decimal)? {
        switch total?.kind {
        case .number: total.map { (true, $0.value) }
        case .currency(let code):
            total.flatMap { rates.convert($0.value, from: code, to: currency) }.map { (false, $0) }
        case nil: nil
        }
    }

    /// 匹配标题或正文，忽略大小写和变音符号。空白查询不匹配任何账单。
    public func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return false }
        return displayTitle.localizedStandardContains(query) || text.localizedStandardContains(query)
    }
}
