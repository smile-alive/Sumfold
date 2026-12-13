import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

struct BillSortTests {
    @Test func titleUsesFinderNaturalOrderAndFallsBackToTheFileName() async throws {
        try await withTemporaryDirectory { root in
            try write("# 10 月\n¥1", to: root.appending(path: "a.sumfold"))
            try write("# 2 月\n¥1", to: root.appending(path: "b.sumfold"))
            try write("", to: root.appending(path: "3 月.sumfold"))
            try write("# 1 月\n¥1", to: root.appending(path: "c.sumfold"))
            let bills = try Library.scan(root, precision: 2, rates: .builtIn).bills

            let ascending = BillSort.title.sorted(bills.reversed(), currency: "CNY", rates: .builtIn)
            let descending = BillSort.title.sorted(bills, reversed: true, currency: "CNY", rates: .builtIn)

            #expect(ascending.map(\.displayTitle) == ["1 月", "2 月", "3 月", "10 月"])
            #expect(descending.map(\.displayTitle) == ["10 月", "3 月", "2 月", "1 月"])
        }
    }

    @Test func titleFollowsTheShownTextWhenDuplicateTitlesShowFileNames() async throws {
        try await withTemporaryDirectory { root in
            try write("# X\n¥1", to: root.appending(path: "a.sumfold"))
            try write("# X\n¥1", to: root.appending(path: "z.sumfold"))
            try write("# Y\n¥1", to: root.appending(path: "m.sumfold"))
            let bills = try Library.scan(root, precision: 2, rates: .builtIn).bills
            let titles = Bill.listTitles(bills)

            let shown = BillSort.title.sorted(bills.reversed(), currency: "CNY", rates: .builtIn, titles: titles)
                .map { titles[$0.url, default: $0.displayTitle] }

            #expect(shown == ["a", "Y", "z"])
        }
    }

    @Test func amountConvertsToTheDisplayCurrencyThenNumbersThenBillsWithoutOne() async throws {
        try await withTemporaryDirectory { root in
            try write("# A pct\n50%", to: root.appending(path: "a.sumfold"))
            try write("# B gbp\n100 GBP", to: root.appending(path: "b.sumfold"))
            try write("# C empty\n// nothing", to: root.appending(path: "c.sumfold"))
            try write("# D usd\n$20", to: root.appending(path: "d.sumfold"))
            try write("# E cny\n¥100", to: root.appending(path: "e.sumfold"))
            try write("# F number\n80", to: root.appending(path: "f.sumfold"))
            try write("# G eur\n€10", to: root.appending(path: "g.sumfold"))
            try write("# H number\n5000", to: root.appending(path: "h.sumfold"))
            // 故意不含 GBP，没有汇率的账单要排在最后。
            let rates = ExchangeRates(
                timestamp: .now,
                rates: ["USD": 1, "CNY": Decimal(string: "6.672") ?? 0, "EUR": Decimal(string: "0.92") ?? 0])
            let bills = try Library.scan(root, precision: 2, rates: rates).bills

            let inYuan = BillSort.amount.sorted(bills, currency: "CNY", rates: rates)
            let inDollars = BillSort.amount.sorted(bills, currency: "USD", rates: rates)
            let smallFirst = BillSort.amount.sorted(bills, reversed: true, currency: "CNY", rates: rates)

            let expected = ["D usd", "E cny", "G eur", "H number", "F number", "A pct", "B gbp", "C empty"]
            #expect(inYuan.map(\.title) == expected)
            #expect(inDollars.map(\.title) == expected)
            // 方向只改变金额段和纯数字段内部的顺序，没有值的账单仍在最后。
            #expect(
                smallFirst.map(\.title) == [
                    "G eur", "E cny", "D usd", "F number", "H number", "A pct", "B gbp", "C empty",
                ])
        }
    }

    @Test func datesSortNewestFirstByDefaultAndTiesByTitle() async throws {
        try await withTemporaryDirectory { root in
            try bill("a", in: root, created: "2020-01-01T00:00:00Z", modified: "2025-01-01T00:00:00Z")
            try bill("b", in: root, created: "2022-01-01T00:00:00Z", modified: "2023-01-01T00:00:00Z")
            try bill("c", in: root, created: "2021-01-01T00:00:00Z", modified: "2024-01-01T00:00:00Z")
            try bill("d", in: root, created: "2020-01-01T00:00:00Z", modified: "2022-01-01T00:00:00Z")
            let bills = try Library.scan(root, precision: 2, rates: .builtIn).bills

            func titles(_ sort: BillSort, reversed: Bool = false) -> [String] {
                sort.sorted(bills, reversed: reversed, currency: "CNY", rates: .builtIn).map(\.title)
            }

            #expect(titles(.created) == ["b", "c", "a", "d"])
            #expect(titles(.modified) == ["a", "c", "b", "d"])
            // 日期相同的 a 和 d 换了方向仍按标题升序。
            #expect(titles(.created, reversed: true) == ["a", "d", "c", "b"])
            #expect(titles(.modified, reversed: true) == ["d", "b", "c", "a"])
        }
    }

    @Test func settingsDefaultToDateEditedNewestFirstGroupedAndGroupOnlyByDate() {
        #expect(ListSettings().effectiveSort == .modified)
        #expect(ListSettings().effectiveGroupsByDate)
        #expect(ListSettings().isDefault)
        #expect(!ListSettings(sort: .created, groupsByDate: false).effectiveGroupsByDate)
        #expect(!ListSettings(sort: .title, groupsByDate: true).effectiveGroupsByDate)
        #expect(!ListSettings(sort: .amount).effectiveGroupsByDate)
        #expect(!ListSettings(reversed: true).isDefault)
    }

    @Test func dateGroupsFollowNotes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try Date("2026-12-12T15:00:00+08:00", strategy: .iso8601)
        func group(_ date: String) throws -> DateGroup {
            DateGroup(try Date(date, strategy: .iso8601), now: now, calendar: calendar)
        }

        #expect(try group("2026-12-12T00:01:00+08:00") == .today)
        #expect(try group("2026-12-13T09:00:00+08:00") == .today)
        #expect(try group("2026-12-11T23:59:00+08:00") == .yesterday)
        #expect(try group("2026-12-10T08:00:00+08:00") == .previous7Days)
        #expect(try group("2026-12-05T08:00:00+08:00") == .previous7Days)
        #expect(try group("2026-12-04T08:00:00+08:00") == .previous30Days)
        #expect(try group("2026-11-12T08:00:00+08:00") == .previous30Days)
        #expect(try group("2026-11-11T08:00:00+08:00") == .month(11))
        #expect(try group("2026-01-01T00:00:00+08:00") == .month(1))
        #expect(try group("2025-12-31T23:59:00+08:00") == .year(2025))
    }

    @Test func groupingKeepsTheSortedOrderAndSkipsEmptyGroups() async throws {
        try await withTemporaryDirectory { root in
            try bill("a", in: root, created: "2026-12-12T01:00:00Z", modified: "2026-12-12T01:00:00Z")
            try bill("b", in: root, created: "2026-12-12T00:30:00Z", modified: "2026-12-12T00:30:00Z")
            try bill("c", in: root, created: "2026-10-01T00:00:00Z", modified: "2026-10-01T00:00:00Z")
            try bill("d", in: root, created: "2024-05-01T00:00:00Z", modified: "2024-05-01T00:00:00Z")
            let bills = try Library.scan(root, precision: 2, rates: .builtIn).bills
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let now = try Date("2026-12-12T12:00:00Z", strategy: .iso8601)

            func grouped(reversed: Bool) -> [String] {
                let sorted = BillSort.modified.sorted(bills, reversed: reversed, currency: "CNY", rates: .builtIn)
                return DateGroup.grouping(sorted, by: .modified, now: now, calendar: calendar)
                    .map { "\($0.group):\($0.bills.map(\.title).joined())" }
            }

            #expect(grouped(reversed: false) == ["today:ab", "month(10):c", "year(2024):d"])
            #expect(grouped(reversed: true) == ["year(2024):d", "month(10):c", "today:ba"])
        }
    }

    @Test func searchMatchesTitleOrTextIgnoringCase() async throws {
        try await withTemporaryDirectory { root in
            try write("# Rent\n¥4800 // 押一付一", to: root.appending(path: "a.sumfold"))
            try write("Café $5", to: root.appending(path: "b.sumfold"))
            let bills = try Library.scan(root, precision: 2, rates: .builtIn).bills

            #expect(bills.filter { $0.matches("rent") }.map(\.title) == ["Rent"])
            #expect(bills.filter { $0.matches("押一") }.map(\.title) == ["Rent"])
            #expect(bills.filter { $0.matches("cafe") }.count == 1)
            #expect(bills.filter { $0.matches("  ") }.isEmpty)
        }
    }

    @Test func settingKeysFollowAMovedFolderAndItsDescendants() {
        let sorts = [
            "/": "title", "记账": "amount", "记账/2026": "created", "记账/2026/12 月": "created", "记账本": "modified",
            "旅行/记账": "title",
        ]

        let moved = Library.relocatingKeys(sorts, from: "记账", to: "旅行/记账")

        #expect(
            moved == [
                "/": "title", "旅行/记账": "amount", "旅行/记账/2026": "created", "旅行/记账/2026/12 月": "created",
                "记账本": "modified",
            ])
        #expect(Library.relocatingKeys(sorts, from: "没有", to: "别处") == sorts)
    }

    private func bill(_ name: String, in root: URL, created: String, modified: String) throws {
        let url = root.appending(path: "\(name).sumfold")
        try write("# \(name)", to: url)
        try FileManager.default.setAttributes(
            [
                .creationDate: try Date(created, strategy: .iso8601),
                .modificationDate: try Date(modified, strategy: .iso8601),
            ],
            ofItemAtPath: url.path)
    }
}
