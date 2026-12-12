import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

/// 100 个账单的文件夹合计要在 100 ms 内。按 app 拿到它的方式计时，从磁盘读目录树再加起来。
@Suite(.serialized)
struct LibraryBenchmarks {
    @Test func scanAndTotal100Bills() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LibraryBenchmarks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = (1...28).map { "item_\($0) = $\($0).50 in CNY" } + ["小计 = sum", "// 备注"]
        let bill = "# 账单\n" + lines.joined(separator: "\n")
        for index in 0..<100 {
            let folder = root.appending(path: "\(2020 + index % 5)/\(index % 12 + 1) 月")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(bill.utf8).write(to: folder.appending(path: "bill \(index).\(Library.billExtension)"))
        }

        let median = medianDuration(runs: 11) {
            (try? Library.scan(root, precision: 2, rates: .builtIn))?.total(in: "CNY", rates: .builtIn, precision: 2)
        }

        let total = try Library.scan(root, precision: 2, rates: .builtIn).total(
            in: "CNY", rates: .builtIn, precision: 2)
        #expect(total != nil)
        print("scanAndTotal100Bills median: \(median)")
        // M 系列 Mac 的 release 构建和其他 benchmark 一起跑，实测约 17 ms。
        #expect(median < .milliseconds(50))
    }
}
