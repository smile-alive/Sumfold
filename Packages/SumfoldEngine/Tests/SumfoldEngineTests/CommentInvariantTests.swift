import Foundation
import SumfoldEngine
import Testing

/// 对任意一份文本，删掉所有注释后，其余每一行的结果、提示和账单的值都不变。行尾注释去掉注释部分，只有注释的行整行删掉。
/// 语料是全部回归用例的输入，再给每份加上行尾注释和整行注释。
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

    /// 空行和只有空白的行不加行尾注释，因为加上注释就会变成只有注释的行，不再结束 `sum` 的范围。
    static func commented(_ text: String, _ comment: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .flatMap { line -> [String] in
                [line.allSatisfy(isBlank) ? String(line) : line + " " + comment, comment]
            }
            .joined(separator: "\n")
    }

    /// 计算规则规范 docs/rules.md 1.6 的空白：空格、制表符、NBSP 和全角空格。细空格、窄空格不是空白。
    static func isBlank(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\u{00A0}" || character == "\u{3000}"
    }

    /// 和引擎分开写的删注释实现。`//` 在行首或空白后面时删到行尾，删完只剩空白的行整行删掉。`kept` 是留下的行在原文里的下标。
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
        let evaluation = Calculator.evaluate(text, rates: rates)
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
            total: evaluation.total.fileTotal?.result
                ?? (evaluation.total == .cannotCalculate ? "cannotCalculate" : nil))
    }

    /// 删掉注释后的结果。整份都是注释时删完没有行，而空字符串仍算一行，所以单独处理。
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
            // 加上的注释删掉后和原文删掉注释后一样，加注释的方式本身没有改变原文的含义。
            #expect(Self.strippedOutcome(commented).outcome == Self.strippedOutcome(text).outcome, "\(text)")
        }
    }

    @Test func strippingRemovesCommentLines() {
        let stripped = Self.strippingComments("$1 // a\n// b\n\n  // c\nx//y")

        #expect(stripped.text == "$1 \n\nx//y")
        #expect(stripped.kept == [0, 2, 4])
    }
}
