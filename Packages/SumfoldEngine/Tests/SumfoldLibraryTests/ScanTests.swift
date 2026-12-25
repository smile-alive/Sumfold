import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

struct ScanTests {
    @Test func listsFoldersAndBillsWithTitlePreviewAndTotal() async throws {
        try await withTemporaryDirectory { root in
            try write("# 房租\n\n  // 十二月  \n¥4800\n", to: root.appending(path: "记账/房租.sumfold"))
            try write("$10\n$20\nsum\n", to: root.appending(path: "记账/2026/12 月/a.sumfold"))
            try write("not a bill", to: root.appending(path: "记账/notes.txt"))
            try write("$1", to: root.appending(path: ".hidden/b.sumfold"))
            try write("$1", to: root.appending(path: "记账/.c.sumfold"))
            try write("$1", to: root.appending(path: "Tool.app/Contents/d.sumfold"))

            let library = try Library.scan(root, rates: .builtIn)

            #expect(library.url == root)
            #expect(library.folders.map(\.name) == ["记账"])
            #expect(library.bills.isEmpty)
            let ledger = try #require(library.folders.first)
            #expect(ledger.folders.map(\.name) == ["2026"])
            #expect(ledger.folders.first?.folders.first?.bills.map(\.title) == ["$10"])
            let rent = try #require(ledger.bills.first)
            #expect(ledger.bills.count == 1)
            #expect(rent.title == "房租")
            #expect(rent.preview == "// 十二月")
            #expect(rent.total?.kind == .currency("CNY"))
            #expect(rent.total?.value == 4800)
            #expect(rent.modified.timeIntervalSinceNow > -60)
        }
    }

    /// iOS 的 Documents 在 /var 下，/var 是指向 /private/var 的链接。
    @Test func keepsTheRootPathThroughASymlinkedParent() async throws {
        try await withTemporaryDirectory { directory in
            try write("$1", to: directory.appending(path: "real/Documents/Rent/a.sumfold"))
            let link = directory.appending(path: "link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory.appending(path: "real"))
            let root = link.appending(path: "Documents", directoryHint: .isDirectory)
            try write("$2", to: root.appending(path: "b.sumfold"))

            let library = try Library.scan(root, rates: .builtIn)

            #expect(library.bills.map(\.url.path) == [root.appending(path: "b.sumfold").path])
            #expect(library.folders.first?.url.path == root.appending(path: "Rent").path)
            #expect(library.folders.first?.bills.map(\.url.path) == [root.appending(path: "Rent/a.sumfold").path])
        }
    }

    @Test func fileThatIsNotUTF8IsListedWithoutTotal() async throws {
        try await withTemporaryDirectory { root in
            try Data([0x24, 0x31, 0xFF, 0xFE]).write(to: root.appending(path: "Broken.sumfold"))
            try write("7", to: root.appending(path: "Fine.sumfold"))

            let bills = try Library.scan(root, rates: .builtIn).bills

            #expect(bills.map(\.title) == ["Broken", "7"])
            #expect(bills.map(\.isReadable) == [false, true])
            #expect(bills.first?.total == nil)
            #expect(bills.last?.total?.value == 7)
        }
    }

    @Test func subfolderThatCannotBeListedDoesNotFailTheScan() async throws {
        try await withTemporaryDirectory { root in
            try write("¥1", to: root.appending(path: "a.sumfold"))
            try write("¥2", to: root.appending(path: "Locked/b.sumfold"))
            try write("¥3", to: root.appending(path: "Open/c.sumfold"))
            let locked = root.appending(path: "Locked")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            // 恢复权限后才能清理临时目录。
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

            let library = try Library.scan(root, rates: .builtIn)

            #expect(library.bills.map(\.title) == ["¥1"])
            #expect(library.folders.map(\.name) == ["Locked", "Open"])
            #expect(library.folders.map(\.isReadable) == [false, true])
            #expect(library.folders.first?.bills.isEmpty == true)
            #expect(library.folders.last?.bills.map(\.title) == ["¥3"])
        }
    }

    @Test func symbolicLinksAreNotListed() async throws {
        try await withTemporaryDirectory { root in
            let target = root.appending(path: "outside/target.sumfold")
            try write("$10", to: target)
            let ledger = root.appending(path: "记账")
            try FileManager.default.createDirectory(at: ledger, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(
                at: ledger.appending(path: "link.sumfold"), withDestinationURL: target)
            try FileManager.default.createSymbolicLink(
                at: ledger.appending(path: "linked folder"), withDestinationURL: root.appending(path: "outside"))

            let library = try Library.scan(root, rates: .builtIn)

            let scanned = try #require(library.folders.first { $0.name == "记账" })
            #expect(scanned.bills.isEmpty)
            #expect(scanned.folders.isEmpty)
        }
    }

    @Test func missingRootThrows() {
        let missing = FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID().uuidString)")

        #expect(throws: (any Error).self) { try Library.scan(missing, rates: .builtIn) }
    }

    /// 内容换成同样长度、修改时间也还原，仍得到旧合计，说明没有重新读取。
    @Test func rescanReusesBillsWithTheSameDateAndSize() async throws {
        try await withTemporaryDirectory { root in
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            let bill = root.appending(path: "Sub/a.sumfold")
            try write("$10", to: bill)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: bill.path)
            let first = try Library.scan(root, rates: .builtIn)

            try write("$20", to: bill)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: bill.path)
            let reused = try Library.scan(root, rates: .builtIn, reusing: first)
            let fresh = try Library.scan(root, rates: .builtIn)

            #expect(reused.folders.first?.bills.map(\.total?.value) == [10])
            #expect(fresh.folders.first?.bills.map(\.total?.value) == [20])
        }
    }

    @Test func rescanReadsChangedAndNewBillsAndDropsDeletedOnes() async throws {
        try await withTemporaryDirectory { root in
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            let names = ["deleted", "newer", "resized"]
            for name in names {
                let url = root.appending(path: "\(name).sumfold")
                try write("$10", to: url)
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            }
            let first = try Library.scan(root, rates: .builtIn)

            try FileManager.default.removeItem(at: root.appending(path: "deleted.sumfold"))
            try write("$20", to: root.appending(path: "newer.sumfold"))
            let resized = root.appending(path: "resized.sumfold")
            try write("$300", to: resized)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: resized.path)
            try write("$4", to: root.appending(path: "added.sumfold"))
            let second = try Library.scan(root, rates: .builtIn, reusing: first)

            #expect(second.bills.map(\.total?.value) == [4, 20, 300])
            #expect(try second == Library.scan(root, rates: .builtIn))
        }
    }

    @Test func rescanRetriesBillsThatCouldNotBeRead() async throws {
        try await withTemporaryDirectory { root in
            let bill = root.appending(path: "a.sumfold")
            try write("$10", to: bill)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: bill.path)
            let first = try Library.scan(root, rates: .builtIn)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: bill.path)

            let second = try Library.scan(root, rates: .builtIn, reusing: first)

            #expect(first.bills.map(\.isReadable) == [false])
            #expect(second.bills.map(\.total?.value) == [10])
        }
    }

    @Test func itemsThatAreNotDownloadedAreListedWithoutBeingRead() async throws {
        try await withTemporaryDirectory { root in
            for path in ["Cloud", "Local", "Sub/Cloud", "Cloud folder/a"] {
                try write("$10", to: root.appending(path: "\(path).sumfold"))
            }
            let cloud = ["Cloud.sumfold", "Cloud folder"]

            let first = try Library.scan(root, rates: .builtIn) { cloud.contains($0.lastPathComponent) }

            #expect(first.bills.map(\.title) == ["Cloud", "$10"])
            #expect(first.bills.map(\.isDownloaded) == [false, true])
            #expect(first.bills.map(\.total?.value) == [nil, 10])
            #expect(first.folders.map(\.isDownloaded) == [false, true])
            #expect(first.folders.first?.bills.isEmpty == true)
            let missing = ["Cloud.sumfold", "Cloud folder", "Sub/Cloud.sumfold"].map { root.appending(path: $0).path }
            #expect(first.notDownloaded.map(\.path).sorted() == missing.sorted())

            let second = try Library.scan(root, rates: .builtIn, reusing: first)

            #expect(second.notDownloaded.isEmpty)
            #expect(try second == Library.scan(root, rates: .builtIn))
        }
    }

    @Test func duplicateTitlesInAListShowFileNamesAcrossGroups() async throws {
        try await withTemporaryDirectory { root in
            try write("# 房租\n¥4800", to: root.appending(path: "房租.sumfold"))
            try write("# 房租\n¥4900", to: root.appending(path: "Sub/房租 2.sumfold"))
            try write("# 水电\n¥200", to: root.appending(path: "a.sumfold"))
            try write("", to: root.appending(path: "Sub/水电.sumfold"))
            try write("# 网费\n¥100", to: root.appending(path: "b.sumfold"))
            let library = try Library.scan(root, rates: .builtIn)
            let bills = library.bills + library.folders.flatMap(\.bills)

            let titles = Bill.listTitles(bills)

            #expect(
                Dictionary(uniqueKeysWithValues: titles.map { ($0.key.lastPathComponent, $0.value) }) == [
                    "房租.sumfold": "房租", "房租 2.sumfold": "房租 2", "a.sumfold": "a", "水电.sumfold": "水电",
                    "b.sumfold": "网费",
                ])
            #expect(Bill.listTitles(library.bills).values.sorted() == ["房租", "水电", "网费"])
        }
    }

    // 汇率随快照更新，这里只检查币种覆盖范围。
    @Test func builtInRatesCoverCommonCurrencies() {
        let rates = ExchangeRates.builtIn.rates

        #expect(rates.count > 150)
        #expect(rates["USD"] == 1)
        for code in ["CNY", "AED", "EUR", "JPY", "GBP", "HKD"] {
            #expect((rates[code] ?? 0) > 0, "\(code)")
        }
    }

    // 经 Double 转换会引入二进制舍入误差。
    @Test func ratesDecodeAsExactDecimals() throws {
        let json = #"{"base":"USD","timestamp":1796914800,"rates":{"JPY":161.64516667,"BTC":0.000020839029}}"#

        let rates = try JSONDecoder().decode(ExchangeRates.self, from: Data(json.utf8)).rates

        #expect(rates["JPY"] == Decimal(string: "161.64516667"))
        #expect(rates["BTC"] == Decimal(string: "0.000020839029"))
    }
}
