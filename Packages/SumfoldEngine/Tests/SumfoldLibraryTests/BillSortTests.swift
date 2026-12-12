import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

struct BillSortTests {
    @Test func nameUsesFinderNaturalOrderAndFallsBackToTheFileName() async throws {
        try await withTemporaryDirectory { root in
            try write("# 10 月\n¥1", to: root.appending(path: "a.sumfold"))
            try write("# 2 月\n¥1", to: root.appending(path: "b.sumfold"))
            try write("", to: root.appending(path: "3 月.sumfold"))
            try write("# 1 月\n¥1", to: root.appending(path: "c.sumfold"))
            let bills = try Library.scan(root, precision: 2, rates: .builtIn).bills

            let sorted = BillSort.name.sorted(bills.reversed(), currency: "CNY", rates: .builtIn)

            #expect(sorted.map(\.displayTitle) == ["1 月", "2 月", "3 月", "10 月"])
        }
    }

    @Test func nameFollowsTheShownTextWhenDuplicateTitlesShowFileNames() async throws {
        try await withTemporaryDirectory { root in
            try write("# X\n¥1", to: root.appending(path: "a.sumfold"))
            try write("# X\n¥1", to: root.appending(path: "z.sumfold"))
            try write("# Y\n¥1", to: root.appending(path: "m.sumfold"))
            // 另一组里也有个 X：重名跨分组判断，这一组里的 X 也显示文件名。
            try write("# X\n¥1", to: root.appending(path: "Sub/b.sumfold"))
            try write("# W\n¥1", to: root.appending(path: "Sub/c.sumfold"))
            let library = try Library.scan(root, precision: 2, rates: .builtIn)
            let sub = try #require(library.folders.first).bills
            let titles = Bill.listTitles(library.bills + sub)

            func shown(_ bills: [Bill]) -> [String] {
                BillSort.name.sorted(bills.reversed(), currency: "CNY", rates: .builtIn, titles: titles)
                    .map { titles[$0.url, default: $0.displayTitle] }
            }

            #expect(shown(library.bills) == ["a", "Y", "z"])
            #expect(shown(sub) == ["b", "W"])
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
            // 故意不含 GBP：没有汇率的账单要排在最后。
            let rates = ExchangeRates(
                timestamp: .now,
                rates: ["USD": 1, "CNY": Decimal(string: "6.672") ?? 0, "EUR": Decimal(string: "0.92") ?? 0])
            let bills = try Library.scan(root, precision: 2, rates: rates).bills

            let inYuan = BillSort.amount.sorted(bills, currency: "CNY", rates: rates)
            // 纯数字不带币种，比任何金额都大也排在金额之后，彼此按数值排；换显示币种不影响它们。
            let inDollars = BillSort.amount.sorted(bills, currency: "USD", rates: rates)

            #expect(
                inYuan.map(\.title) == [
                    "D usd", "E cny", "G eur", "H number", "F number", "A pct", "B gbp", "C empty",
                ])
            #expect(
                inDollars.map(\.title) == [
                    "D usd", "E cny", "G eur", "H number", "F number", "A pct", "B gbp", "C empty",
                ])
        }
    }

    @Test func datesSortNewestFirstAndTiesByName() async throws {
        try await withTemporaryDirectory { root in
            func bill(_ name: String, created: String, modified: String) throws {
                let url = root.appending(path: "\(name).sumfold")
                try write("# \(name)", to: url)
                try FileManager.default.setAttributes(
                    [
                        .creationDate: try Date(created, strategy: .iso8601),
                        .modificationDate: try Date(modified, strategy: .iso8601),
                    ],
                    ofItemAtPath: url.path)
            }
            try bill("a", created: "2020-01-01T00:00:00Z", modified: "2025-01-01T00:00:00Z")
            try bill("b", created: "2022-01-01T00:00:00Z", modified: "2023-01-01T00:00:00Z")
            try bill("c", created: "2021-01-01T00:00:00Z", modified: "2024-01-01T00:00:00Z")
            try bill("d", created: "2020-01-01T00:00:00Z", modified: "2022-01-01T00:00:00Z")
            let bills = try Library.scan(root, precision: 2, rates: .builtIn).bills

            #expect(
                BillSort.created.sorted(bills, currency: "CNY", rates: .builtIn).map(\.title) == ["b", "c", "a", "d"])
            #expect(
                BillSort.modified.sorted(bills, currency: "CNY", rates: .builtIn).map(\.title) == ["a", "c", "b", "d"])
        }
    }

    @Test func manualFollowsEachFoldersOwnOrderAndPutsUnlistedBillsLastByName() async throws {
        try await withTemporaryDirectory { root in
            for name in ["a", "b", "c", "d"] { try write("# \(name)", to: root.appending(path: "x/\(name).sumfold")) }
            for name in ["e", "f"] { try write("# \(name)", to: root.appending(path: "x/y/\(name).sumfold")) }
            let x = root.appending(path: "x")
            try Library.saveManualOrder(["c.sumfold", "gone.sumfold", "a.sumfold"], in: x)
            try Library.saveManualOrder(["f.sumfold", "e.sumfold"], in: x.appending(path: "y"))
            let folder = try #require(try Library.scan(root, precision: 2, rates: .builtIn).folders.first)
            let child = try #require(folder.folders.first)
            let bills = folder.bills + child.bills
            let orders = [
                folder.url.path: Library.manualOrder(in: folder.url),
                child.url.path: Library.manualOrder(in: child.url),
            ]

            let sorted = BillSort.manual.sorted(bills, currency: "CNY", rates: .builtIn, manualOrders: orders)
            let withoutOrders = BillSort.manual.sorted(bills.reversed(), currency: "CNY", rates: .builtIn)

            #expect(sorted.map(\.title) == ["c", "a", "b", "d", "f", "e"])
            #expect(withoutOrders.map(\.title) == ["e", "f", "a", "b", "c", "d"])
        }
    }

    @Test func onlyFoldersWhoseOwnOrderChangedNeedAnOrderFile() async throws {
        try await withTemporaryDirectory { root in
            for name in ["a", "b"] { try write("", to: root.appending(path: "x/\(name).sumfold")) }
            for name in ["c", "d"] { try write("", to: root.appending(path: "x/y/\(name).sumfold")) }
            let folder = try #require(try Library.scan(root, precision: 2, rates: .builtIn).folders.first)
            let group = folder.bills + (folder.folders.first?.bills ?? [])
            let (a, b, c, d) = (group[0], group[1], group[2], group[3])

            let withinChild = Library.manualOrderChanges(from: group, to: [a, b, d, c])
            // c 拖到 b 前面跨了文件夹，两个文件夹内部的顺序都没变。
            let acrossFolders = Library.manualOrderChanges(from: group, to: [a, c, b, d])

            #expect(withinChild == [d.url.deletingLastPathComponent().path: ["d.sumfold", "c.sumfold"]])
            #expect(acrossFolders.isEmpty)
            #expect(Library.manualOrderChanges(from: group, to: group).isEmpty)
        }
    }

    @Test func orderFileIsOneNamePerLineAndScanIgnoresIt() async throws {
        try await withTemporaryDirectory { root in
            try write("¥1", to: root.appending(path: "2 月.sumfold"))
            try write("¥2", to: root.appending(path: "10 月.sumfold"))
            let before = try Library.scan(root, precision: 2, rates: .builtIn)

            try Library.saveManualOrder(["10 月.sumfold", "2 月.sumfold"], in: root)

            let file = root.appending(path: ".sumfold-order")
            #expect(try Data(contentsOf: file) == Data("10 月.sumfold\n2 月.sumfold\n".utf8))
            #expect(Library.manualOrder(in: root) == ["10 月.sumfold", "2 月.sumfold"])
            #expect(try Library.scan(root, precision: 2, rates: .builtIn) == before)
            #expect(Library.manualOrder(in: root.appending(path: "missing")).isEmpty)
        }
    }

    @Test func sortKeysFollowAMovedFolderAndItsDescendants() {
        let sorts = [
            "/": "name", "记账": "amount", "记账/2026": "manual", "记账/2026/12 月": "created", "记账本": "modified",
            "旅行/记账": "name",
        ]

        let moved = BillSort.relocatingKeys(sorts, from: "记账", to: "旅行/记账")

        #expect(
            moved == [
                "/": "name", "旅行/记账": "amount", "旅行/记账/2026": "manual", "旅行/记账/2026/12 月": "created",
                "记账本": "modified",
            ])
        #expect(BillSort.relocatingKeys(sorts, from: "没有", to: "别处") == sorts)
    }
}
