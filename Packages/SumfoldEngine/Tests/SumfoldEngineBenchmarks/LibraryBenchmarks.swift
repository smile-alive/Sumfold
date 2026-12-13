import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

/// 计时包含目录遍历、文件读取和每份账单的计算。
@Suite(.serialized)
struct LibraryBenchmarks {
    @Test func scan100Bills() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LibraryBenchmarks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = (1...28).map { "item_\($0) = $\($0).50 in CNY" } + ["小计 = sum", "// 备注"]
        let bill = "# 账单\n" + lines.joined(separator: "\n")
        for index in 0..<100 {
            let folder = root.appending(path: "\(2020 + index % 5)/\(index % 12 + 1) 月")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(bill.utf8).write(to: folder.appending(path: "bill \(index).\(Library.billExtension)"))
        }

        let median = medianDuration(runs: 11) { try? Library.scan(root, precision: 2, rates: .builtIn) }

        let tree = try Library.scan(root, precision: 2, rates: .builtIn)
        #expect(tree.folders.flatMap(\.folders).flatMap(\.bills).allSatisfy { $0.total != nil })
        print("scan100Bills median: \(median)")
        #expect(median < .milliseconds(50))
    }
}
