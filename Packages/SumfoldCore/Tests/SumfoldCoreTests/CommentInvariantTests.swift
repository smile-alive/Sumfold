import Foundation
import SumfoldCore
import Testing

/// 删除注释后，其余行的结果、提示和账单合计应保持不变。
struct CommentInvariantTests {
    static let corpus: [String] = {
        let fixtures = (try? FixtureCase.load(FixtureCase.lineFiles + ["totals"])) ?? []
        let extra = [
            "标签 x://y $5 // 备注",
            "$1\n   \n$3\nsum",
            "a//b 5",
            "$1\n// 注释\n$2\nsum",
            "$1\n// 注释\n\n$2\nsum",
            "小计 = sum // Σ",
            "房租 = ¥4800 //Σ\n押金 = ¥1000",
            "\u{3000}// 全角空格后的注释\n$3",
            "房租 = ¥4800\n// 注释\n人数 = 4\nsum",
        ]
        return fixtures.map(\.input) + extra
    }()

    /// 空行会结束 `sum` 的范围，给它加注释会改变含义。
    static func commented(_ text: String, _ comment: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .flatMap { line -> [String] in
                [line.allSatisfy(isBlank) ? String(line) : line + " " + comment, comment]
            }
            .joined(separator: "\n")
    }

    /// 空白字符按 docs/rules.md 第 1.6 节判断。
    static func isBlank(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\u{00A0}" || character == "\u{3000}"
    }

    /// 独立于引擎识别注释，保留原行号以核对 `sum` 的错误提示。
    static func strippingComments(_ text: String) -> (text: String, kept: [Int]) {
        var lines: [Substring] = []
        var kept: [Int] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var code = line
            var previous: Character?
            var position = line.startIndex
            while position < line.endIndex {
                if line[position...].hasPrefix("//"), previous.map(isBlank) ?? true {
                    code = line[..<position]
                    break
                }
                previous = line[position]
                position = line.index(after: position)
            }
            if code.count < line.count, code.allSatisfy(isBlank) { continue }
            lines.append(code)
            kept.append(index)
        }
        return (lines.joined(separator: "\n"), kept)
    }

    struct Outcome: Equatable {
        var lines: [String]
        var total: String?
    }

    static func outcome(_ text: String, keeping kept: [Int]? = nil) -> Outcome {
        let rates = ExchangeRates(timestamp: .now, rates: ["USD": 1, "CNY": 6.678, "EUR": 0.92, "JPY": 161])
        // 多取几位，免得舍入盖住小的差别。
        let precision = 10
        let evaluation = Calculator.evaluate(text, precision: precision, rates: rates)
        let kept = kept ?? Array(evaluation.lines.indices)
        func renumber(_ number: Int) -> String {
            kept.firstIndex(of: number - 1).map { String($0 + 1) } ?? "removed \(number)"
        }
        return Outcome(
            lines: kept.map { index in
                let line = evaluation.lines[index]
                let issue =
                    if case .sumMixesNumbers(let number) = line.issue {
                        "sumMixesNumbers:\(renumber(number))"
                    } else {
                        describe(line.issue) ?? "-"
                    }
                return "\(line.result ?? "-") \(issue)"
            },
            total: evaluation.total.fileTotal?.formatted(precision: precision)
                ?? (evaluation.total == .cannotCalculate ? "cannotCalculate" : nil))
    }

    /// 删光注释行后剩下零行，直接计算空字符串却会得到一行。
    static func strippedOutcome(_ text: String) -> (outcome: Outcome, kept: [Int]) {
        let stripped = strippingComments(text)
        let outcome = stripped.kept.isEmpty ? Outcome(lines: [], total: nil) : Self.outcome(stripped.text)
        return (outcome, stripped.kept)
    }

    static func expectInvariant(_ text: String) {
        let (expected, kept) = strippedOutcome(text)
        #expect(outcome(text, keeping: kept) == expected, "\(text)")
    }

    @Test func corpusIsNotEmpty() {
        #expect(Self.corpus.count > 100)
    }

    @Test(arguments: ["// 备注 $5 + 3 Σ sum", "//10 * 2", "// 1e3 rent + sum prev"])
    func removingCommentsChangesNothing(comment: String) {
        for text in Self.corpus {
            let commented = Self.commented(text, comment)
            Self.expectInvariant(text)
            Self.expectInvariant(commented)
            #expect(Self.strippedOutcome(commented).outcome == Self.strippedOutcome(text).outcome, "\(text)")
        }
    }

    @Test func strippingRemovesCommentLines() {
        let stripped = Self.strippingComments("$1 // a\n// b\n\n  // c\nx//y")

        #expect(stripped.text == "$1 \n\nx//y")
        #expect(stripped.kept == [0, 2, 4])
    }
}
