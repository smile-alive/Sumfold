import Foundation
import SumfoldEngine
import Testing

struct IssueTests {
    @Test(
        arguments: [
            ("买菜", "买菜"),
            ("Lunch with friends", "Lunch"),
            ("TODO: ask for the invoice", "TODO"),
            ("备注：发票已开", "备注"),
            ("Tom & Jerry", "Tom"),
            ("午饭 (和同事)", "午饭"),
            ("abc +", "abc"),
            ("Coffee $4.50", "Coffee"),
            ("$45 - dinner with Tom", "dinner"),
        ] as [(String, String)])
    func proseIsUnknown(line: String, word: String) {
        let evaluation = Calculator.evaluate(line).lines[0]

        #expect(evaluation.result == nil)
        #expect(evaluation.issue == .unknownWord(word))
    }

    @Test func headingsCommentsAndBlankLinesStaySilent() {
        let lines = Calculator.evaluate("# 12 月 2026\n// 10 / 0\n\n   \n#").lines

        #expect(lines.allSatisfy { $0.result == nil && $0.issue == nil })
    }

    @Test(arguments: [
        ("10 / 0", LineIssue.cannotCalculate),
        ("$10 +", .cannotCalculate),
        ("12 | 10", .unknownWord("|")),
        ("$10 in CNY", .cannotCalculate),
        ("$5 * $3", .cannotCalculate),
        ("6 (3)", .cannotCalculate),
        ("prev * 2", .unknownWord("prev")),
        ("5 kg in USD", .unknownWord("kg")),
        ("sum = 2", .nameIsReserved("sum")),
        ("IN = 2", .nameIsReserved("IN")),
        ("1bad = 8", .nameStartsWithDigit("1bad")),
        ("1 月 = ¥300", .cannotCalculate),
        ("my rent = 5", .cannotCalculate),
        ("= 5", .cannotCalculate),
        ("$ = 2", .nameIsReserved("$")),
    ])
    func lineShowsIssue(line: String, issue: LineIssue) {
        let evaluation = Calculator.evaluate(line).lines[0]

        #expect(evaluation.result == nil)
        #expect(evaluation.issue == issue)
    }

    @Test func variableReferenceThatFailsCannotBeCalculated() {
        let lines = Calculator.evaluate("房租 = ¥4800\n房租 / 0\n房租 in USD").lines

        #expect(lines.map(\.issue) == [nil, .cannotCalculate, .cannotCalculate])
    }

    @Test func issueLineHasNoResultAnywhere() {
        let evaluation = Calculator.evaluate("$5\n10 / 0\nsum\n\n$7\nx = 10 / 0\nx * 2").lines

        #expect(evaluation.map(\.result) == ["5.00 USD", nil, nil, nil, "7.00 USD", nil, nil])
        #expect(
            evaluation.map(\.issue) == [
                nil, .cannotCalculate, .cannotCalculate, nil, nil, .cannotCalculate, .cannotCalculate,
            ])
        let total = Calculator.evaluate("$5\n10 / 0")
        #expect(total.total == nil)
        #expect(total.totalCannotCalculate)
    }

    @Test(
        arguments: [
            ("35 + 60 =", [.cannotCalculate]),
            ("¥100 =", [.cannotCalculate]),
            ("$5\n¥10\nsum + 1", [nil, nil, .cannotCalculate]),
            ("rent / 4", [.unknownWord("rent")]),
            ("rent ^ 2", [.unknownWord("rent")]),
            ("x is 5\nx * 2", [.unknownWord("x"), .unknownWord("x")]),
            ("x = 10 / 0\nx + 1", [.cannotCalculate, .cannotCalculate]),
            ("x = 5\nx = 10 / 0\nx + 1", [nil, .cannotCalculate, .cannotCalculate]),
        ] as [(String, [LineIssue?])])
    func lineThatYieldsNothingShowsIssue(input: String, issues: [LineIssue?]) {
        let lines = Calculator.evaluate(input).lines

        #expect(lines.map(\.issue) == issues)
        #expect(lines.map(\.result).last == .some(nil))
    }

    @Test(arguments: [
        ("3 times 4 plus 5", "times"),
        ("午饭 ¥35 晚饭 ¥60", "午饭"),
        ("1) 午饭 ¥35", "午饭"),
        ("$-5 午饭", "午饭"),
    ])
    func firstUnknownWins(line: String, word: String) {
        #expect(Calculator.evaluate(line).lines[0].issue == .unknownWord(word))
    }
}
