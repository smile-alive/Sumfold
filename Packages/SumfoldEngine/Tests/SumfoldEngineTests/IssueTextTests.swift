import Foundation
import SumfoldEngine
import Testing

/// 报错文案由 App/Localizable.xcstrings 提供（键是 App/BillEditor.swift 里的英文原文），docs/rules.md 10.1 的表格
/// 是给人看的同一份文案。这里逐格比对，改了翻译或文档的任何一边，另一边没跟上就失败。
struct IssueTextTests {
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { let value: String }
                let stringUnit: Unit?
            }
            let extractionState: String?
            let localizations: [String: Localization]?
        }
        let strings: [String: Entry]
    }

    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// 表格第一列的写法。新增 LineIssue 时这里编译失败，提醒在 docs/rules.md 10.1 补一行。
    private static func caseName(_ issue: LineIssue) -> String {
        switch issue {
        case .unknownWord: "unknownWord(String)"
        case .cannotCalculate: "cannotCalculate"
        case .nameIsReserved: "nameIsReserved(String)"
        case .nameStartsWithDigit: "nameStartsWithDigit(String)"
        case .sumMixesNumbers: "sumMixesNumbers(line: Int)"
        }
    }

    private static let samples: [LineIssue] = [
        .unknownWord("x"), .cannotCalculate, .nameIsReserved("x"), .nameStartsWithDigit("x"), .sumMixesNumbers(line: 1),
    ]

    /// 文档里的示例参数换回格式说明符，得到 xcstrings 里的写法。
    private static func format(_ text: String) -> String {
        text.replacing("xxx", with: "%@").replacing("「sum」", with: "「%@」").replacing("\"sum\"", with: "\"%@\"")
            .replacing(" N ", with: " %lld ")
    }

    @Test func rulesTableMatchesTheStringCatalog() throws {
        let rules = try String(contentsOf: Self.root.appending(path: "docs/rules.md"), encoding: .utf8)
        let catalog = try JSONDecoder().decode(
            Catalog.self, from: Data(contentsOf: Self.root.appending(path: "App/Localizable.xcstrings")))
        var rows: [String: [String]] = [:]
        for line in rules.split(separator: "\n") where line.hasPrefix("| `") {
            let cells = line.dropFirst(2).dropLast(2).components(separatedBy: " | ")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`")) }
            if cells.count == 5 { rows[cells[0]] = cells }
        }
        for issue in Self.samples {
            let name = Self.caseName(issue)
            let row = try #require(rows[name], "docs/rules.md 10.1 缺少 \(name)")
            let key = Self.format(row[3])
            let entry = try #require(catalog.strings[key], "Localizable.xcstrings 缺少 \(key)")
            #expect(entry.extractionState != "stale", "\(key)")
            #expect(entry.localizations?["zh-Hans"]?.stringUnit?.value == Self.format(row[2]), "\(name)")
            #expect(entry.localizations?["zh-Hant"]?.stringUnit?.value == Self.format(row[4]), "\(name)")
        }
    }
}
