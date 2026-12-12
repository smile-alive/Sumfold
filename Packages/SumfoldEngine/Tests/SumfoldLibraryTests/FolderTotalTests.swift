import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

struct FolderTotalTests {
    @Test func addsConvertedCurrenciesAndSubfoldersAndSkipsNumbersAndPercentages() async throws {
        try await withTemporaryDirectory { root in
            try write("¥100", to: root.appending(path: "a.sumfold"))
            try write("$10", to: root.appending(path: "b.sumfold"))
            try write("5", to: root.appending(path: "c.sumfold"))
            try write("50%", to: root.appending(path: "d.sumfold"))
            // 数字后面紧跟的单位名报不认识，这张账单没有值，不影响合计。
            try write("3个", to: root.appending(path: "e.sumfold"))
            try write("€20", to: root.appending(path: "Trip/f.sumfold"))
            let rates = ExchangeRates.builtIn
            let library = try Library.scan(root, precision: 2, rates: rates)
            // 只有百分比行的账单没有可加的行，没有值。
            #expect(library.bills.map(\.total?.kind) == [.currency("CNY"), .currency("USD"), .number, nil, nil])

            let total = try #require(library.total(in: "CNY", rates: rates, precision: 2))

            let dollars = try #require(rates.convert(10, from: "USD", to: "CNY"))
            let euros = try #require(rates.convert(20, from: "EUR", to: "CNY"))
            let expected = 100 + dollars + euros
            #expect(total.value == expected)
            #expect(total.result == Calculator.format(expected, currency: "CNY", precision: 2))
            let trip = try #require(library.folders.first)
            #expect(trip.total(in: "CNY", rates: rates, precision: 2)?.value == euros)
        }
    }

    /// 有金额也有报错行的账单没有值，文件夹合计跳过它，和没有值的账单一样。
    @Test func billWithAnIssueLineAddsNothing() async throws {
        try await withTemporaryDirectory { root in
            try write("¥100\n午饭", to: root.appending(path: "a.sumfold"))
            try write("¥5", to: root.appending(path: "b.sumfold"))

            let library = try Library.scan(root, precision: 2, rates: .builtIn)

            #expect(library.bills.map(\.total?.value) == [nil, 5])
            #expect(library.total(in: "CNY", rates: .builtIn, precision: 2)?.value == 5)
        }
    }

    @Test func numberBillsDoNotAddToAnAmount() async throws {
        try await withTemporaryDirectory { root in
            try write("¥4800", to: root.appending(path: "a.sumfold"))
            try write("4", to: root.appending(path: "b.sumfold"))

            let library = try Library.scan(root, precision: 2, rates: .builtIn)

            let total = try #require(library.total(in: "CNY", rates: .builtIn, precision: 2))
            #expect(total.value == 4800)
            #expect(total.result == "¥4,800.00")
        }
    }

    @Test func onlyNumberBillsTotalAPlainNumber() async throws {
        try await withTemporaryDirectory { root in
            try write("1200.5", to: root.appending(path: "a.sumfold"))
            try write("50%", to: root.appending(path: "b.sumfold"))
            try write("4", to: root.appending(path: "Sub/c.sumfold"))
            // 纯数字不需要汇率，显示币种没有汇率也照样合计。
            let noRates = ExchangeRates(timestamp: .now, rates: [:])

            let library = try Library.scan(root, precision: 2, rates: noRates)

            let total = try #require(library.total(in: "CHF", rates: noRates, precision: 2))
            #expect(total.value == Decimal(string: "1204.5"))
            #expect(total.result == "1,204.50")
        }
    }

    @Test func numberOnlySubfolderShowsItsNumbersButItsParentAddsOnlyAmounts() async throws {
        try await withTemporaryDirectory { root in
            try write("¥100", to: root.appending(path: "a.sumfold"))
            try write("7", to: root.appending(path: "Counts/b.sumfold"))
            try write("3", to: root.appending(path: "Counts/Deeper/c.sumfold"))

            let library = try Library.scan(root, precision: 2, rates: .builtIn)

            #expect(library.total(in: "CNY", rates: .builtIn, precision: 2)?.result == "¥100.00")
            #expect(library.folders.first?.total(in: "CNY", rates: .builtIn, precision: 2)?.result == "10")
        }
    }

    @Test func missingRateMakesTheFolderAndItsAncestorsNil() async throws {
        try await withTemporaryDirectory { root in
            try write("100 GBP", to: root.appending(path: "Deep/Deeper/a.sumfold"))
            try write("¥1", to: root.appending(path: "Other/b.sumfold"))

            let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "CNY": 7])
            let library = try Library.scan(root, precision: 2, rates: rates)

            #expect(library.folders.first?.folders.first?.bills.first?.total?.kind == .currency("GBP"))
            #expect(library.total(in: "CNY", rates: rates, precision: 2) == nil)
            #expect(library.folders.first?.total(in: "CNY", rates: rates, precision: 2) == nil)
            #expect(library.folders.last?.total(in: "CNY", rates: rates, precision: 2)?.value == 1)
            #expect(library.total(in: "CHF", rates: rates, precision: 2) == nil)
        }
    }

    @Test func builtInRatesTotalInADisplayCurrencyNoBillUses() async throws {
        try await withTemporaryDirectory { root in
            try write("¥100", to: root.appending(path: "a.sumfold"))
            try write("$10", to: root.appending(path: "b.sumfold"))
            let rates = ExchangeRates.builtIn

            let library = try Library.scan(root, precision: 2, rates: rates)

            let yuan = try #require(rates.convert(100, from: "CNY", to: "AED"))
            let dollars = try #require(rates.convert(10, from: "USD", to: "AED"))
            #expect(library.total(in: "AED", rates: rates, precision: 2)?.value == yuan + dollars)
        }
    }

    @Test func sameCurrencyNeedsNoRate() async throws {
        try await withTemporaryDirectory { root in
            try write("¥100", to: root.appending(path: "a.sumfold"))
            try write("5", to: root.appending(path: "b.sumfold"))
            let noRates = ExchangeRates(timestamp: .now, rates: [:])

            let library = try Library.scan(root, precision: 2, rates: noRates)

            #expect(library.total(in: "CNY", rates: noRates, precision: 2)?.value == 100)
        }
    }

    @Test func symbolPositionReachesBillAndFolderTotals() async throws {
        try await withTemporaryDirectory { root in
            try write("¥4800", to: root.appending(path: "a.sumfold"))

            let library = try Library.scan(root, precision: 2, rates: .builtIn, symbolPosition: .after)

            #expect(library.bills.first?.total?.result == "4,800.00 ¥")
            #expect(
                library.total(in: "CNY", rates: .builtIn, precision: 2, symbolPosition: .after)?.result == "4,800.00 ¥")
            #expect(library.total(in: "CNY", rates: .builtIn, precision: 2)?.result == "¥4,800.00")
        }
    }

    @Test func emptyFolderTotalsZero() async throws {
        try await withTemporaryDirectory { root in
            let library = try Library.scan(root, precision: 2, rates: .builtIn)

            #expect(library.total(in: "CNY", rates: .builtIn, precision: 2)?.value == 0)
        }
    }

    @Test func onlyPercentagesTotalZeroInTheDisplayCurrency() async throws {
        try await withTemporaryDirectory { root in
            try write("8%", to: root.appending(path: "a.sumfold"))

            let library = try Library.scan(root, precision: 2, rates: .builtIn)

            #expect(library.total(in: "CNY", rates: .builtIn, precision: 2)?.result == "¥0.00")
        }
    }

    @Test func unreadableBillMakesTheFolderAndItsAncestorsNil() async throws {
        try await withTemporaryDirectory { root in
            try write("¥100", to: root.appending(path: "a.sumfold"))
            try write("¥5", to: root.appending(path: "Trip/b.sumfold"))
            try Data([0x24, 0x31, 0xFF, 0xFE]).write(to: root.appending(path: "Trip/Broken.sumfold"))
            try write("¥7", to: root.appending(path: "Other/c.sumfold"))

            let library = try Library.scan(root, precision: 2, rates: .builtIn)

            #expect(library.total(in: "CNY", rates: .builtIn, precision: 2) == nil)
            #expect(library.folders.map { $0.total(in: "CNY", rates: .builtIn, precision: 2)?.value } == [7, nil])
        }
    }

    @Test func folderThatCannotBeListedMakesItsAncestorsNil() async throws {
        try await withTemporaryDirectory { root in
            try write("¥100", to: root.appending(path: "a.sumfold"))
            let locked = root.appending(path: "Locked")
            try write("¥5", to: locked.appending(path: "b.sumfold"))
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

            let library = try Library.scan(root, precision: 2, rates: .builtIn)

            #expect(library.total(in: "CNY", rates: .builtIn, precision: 2) == nil)
            #expect(library.folders.first?.total(in: "CNY", rates: .builtIn, precision: 2) == nil)
        }
    }
}
