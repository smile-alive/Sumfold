import Foundation
import SumfoldEngine
import Testing

/// docs/prd.md 5.12 的计算预算，每项都贴近实测值，退化几倍就会失败。
@Suite(.serialized)
struct EvaluateBenchmarks {
    static let rates = ExchangeRates(
        timestamp: Date(timeIntervalSince1970: 1_796_889_601),
        rates: [
            "USD": 1,
            "CNY": Decimal(sign: .plus, exponent: -3, significand: 6672),
            "EUR": Decimal(sign: .plus, exponent: -6, significand: 920_332),
            "JPY": Decimal(sign: .plus, exponent: -4, significand: 1_610_661),
        ])

    /// 每段 20 行，混合定义、注释、换算、百分比、数量级和 `sum` 的各种行，每段有自己的变量。
    static func note(blocks: Int) -> String {
        (0..<blocks).flatMap { block in
            [
                "# 第 \(block) 周",
                "房租_\(block) = ¥4800",
                "水电_\(block) = ¥236.45",
                "订阅_\(block) = $19.99 in CNY",
                "午饭_\(block) = 45 元 + 12.5 元",
                "咖啡_\(block) = ¥32 * 5 // 拿铁",
                "打车_\(block) = ¥23.5 + 18 + 41 // 三次",
                "折扣_\(block) = 房租_\(block) - 6%",
                "小计_\(block) = sum // 小计",
                "小计_\(block) / 4",
                "小计_\(block) * 2",
                "// 备注",
                "机票_\(block) = 1200 EUR in CNY",
                "酒店_\(block) = $180 * 3 + 5%",
                "门票_\(block) = 100 JPY in CNY",
                "小计_\(block) * 20%",
                "(房租_\(block) + 水电_\(block)) / 2",
                "¥2k + ¥3M - ¥1500",
                "合计_\(block) = sum",
                "",
            ]
        }.joined(separator: "\n")
    }

    @Test func evaluating1000LineNote() {
        let note = Self.note(blocks: 50)
        let evaluation = Calculator.evaluate(note, rates: Self.rates)
        #expect(evaluation.lines.count == 1000)
        #expect(evaluation.lines.count(where: { $0.result != nil }) == 850)
        #expect(evaluation.lines.allSatisfy { $0.issue == nil })

        let median = medianDuration(runs: 21) { Calculator.evaluate(note, rates: Self.rates) }

        // M 系列 Mac 的 release 构建实测约 2.3 ms；预算 6 ms 给机器差异留余量，退化两倍以上才会失败。
        print("evaluating1000LineNote median: \(median)")
        #expect(median < .milliseconds(6))
    }

    /// 一整段每隔一行一个汇总，中间没有空行。`sum * 0 + 5` 让值保持为 5，测的是汇总本身，不是越来越长的数字的格式化。
    @Test func evaluating1000LineBlockOfAggregates() {
        let note = Array(repeating: "5\nsum * 0 + 5", count: 500).joined(separator: "\n")
        #expect(Calculator.evaluate(note).lines.allSatisfy { $0.result == "5" })

        let median = medianDuration(runs: 21) { Calculator.evaluate(note) }

        // M 系列 Mac 的 release 构建实测约 0.7 ms；每个汇总都重新累加整段要 50 ms。
        print("evaluating1000LineBlockOfAggregates median: \(median)")
        #expect(median < .milliseconds(4))
    }

    /// 所有名字首字符相同，就像中文账单里的 `支出_1`、`支出_2`。
    @Test func defining1000VariablesWithOneFirstCharacter() {
        let note = (1...1000).map { "支出_\($0) = \($0) 元" }.joined(separator: "\n")
        #expect(Calculator.evaluate(note).lines.last?.result == "¥1,000.00")

        let median = medianDuration(runs: 21) { Calculator.evaluate(note) }

        // M 系列 Mac 的 release 构建实测约 1.4 ms。
        print("defining1000VariablesWithOneFirstCharacter median: \(median)")
        #expect(median < .milliseconds(6))
    }

    /// 不合语法的旧账单：每行都是说明文字夹着金额，后面跟一长段中文。报了第一处不认识之后照常扫完整行做高亮，文字里的
    /// 每个字都去匹配币种或查变量表的话会慢很多。
    @Test func evaluating1000UnknownChineseLines() {
        let note = (1...1000).map { "午饭 第\($0)天: ¥35 今天和同事一起吃了午饭，午饭很好吃，午饭还送了饮料" }
            .joined(separator: "\n")
        #expect(Calculator.evaluate(note).lines.allSatisfy { $0.issue == .unknownWord("午饭") })

        let median = medianDuration(runs: 21) { Calculator.evaluate(note) }

        // M 系列 Mac 的 release 构建实测约 0.9 ms。
        print("evaluating1000UnknownChineseLines median: \(median)")
        #expect(median < .milliseconds(10))
    }

    /// 粘贴进来的超长行：很长的名字后面跟 `=`，很长的名字定义成一长串加法，以及一长段文字。检查名字或扫描文字时
    /// 每个位置都从行首重来就会变成平方复杂度。
    @Test func longPastedLines() {
        let lines = [
            String(repeating: "a", count: 30_000) + " = 5",
            String(repeating: "午", count: 10_000) + " = " + String(repeating: "5 + ", count: 5_000) + "5",
            String(repeating: "x what is ", count: 10_000),
        ]

        for line in lines {
            let median = medianDuration(runs: 5) { Calculator.evaluate(line) }
            // M 系列 Mac 的 release 构建实测 0.2 到 1.2 ms；平方复杂度时第一行要 200 ms。
            print("longPastedLines median: \(median)")
            #expect(median < .milliseconds(6))
        }
    }

    /// Calculator.evaluate 没有增量模式（见它的文档注释），一次编辑重算整篇；这里测 100 行账单的情况。
    @Test func reEvaluating100LineNoteAfterEdit() {
        let lines = Self.note(blocks: 5).split(separator: "\n", omittingEmptySubsequences: false)
        let edits = (0..<2).map { variant in
            var edited = lines
            edited[41] = "房租_2 = ¥480\(variant)"
            return edited.joined(separator: "\n")
        }
        var edit = 0

        let median = medianDuration(runs: 101) {
            edit += 1
            return Calculator.evaluate(edits[edit % 2], rates: Self.rates)
        }

        // M 系列 Mac 的 release 构建实测约 0.2 ms；预算 0.5 ms 给机器差异留余量。每次编辑的重算超过 1 ms 就该加按行缓存（docs/prd.md 5.12）。
        print("reEvaluating100LineNoteAfterEdit median: \(median)")
        #expect(median < .microseconds(500))
    }
}
