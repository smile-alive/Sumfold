import Foundation
import SumfoldEngine
import Testing

/// 性能预算见 docs/prd.md 第 5.12 节。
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

        print("evaluating1000LineNote median: \(median)")
        #expect(median < .milliseconds(6))
    }

    /// 让每次汇总都显示 5，排除数字变长带来的格式化开销。
    @Test func evaluating1000LineBlockOfAggregates() {
        let note = Array(repeating: "5\nsum * 0 + 5", count: 500).joined(separator: "\n")
        #expect(Calculator.evaluate(note).lines.allSatisfy { $0.result == "5" })

        let median = medianDuration(runs: 21) { Calculator.evaluate(note) }

        print("evaluating1000LineBlockOfAggregates median: \(median)")
        #expect(median < .milliseconds(4))
    }

    @Test func defining1000VariablesWithOneFirstCharacter() {
        let note = (1...1000).map { "支出_\($0) = \($0) 元" }.joined(separator: "\n")
        #expect(Calculator.evaluate(note).lines.last?.result == "1,000.00 CNY")

        let median = medianDuration(runs: 21) { Calculator.evaluate(note) }

        print("defining1000VariablesWithOneFirstCharacter median: \(median)")
        #expect(median < .milliseconds(6))
    }

    /// 遇到未知词后仍要扫描整行以生成高亮。
    @Test func evaluating1000UnknownChineseLines() {
        let note = (1...1000).map { "午饭 第\($0)天: ¥35 今天和同事一起吃了午饭，午饭很好吃，午饭还送了饮料" }
            .joined(separator: "\n")
        #expect(Calculator.evaluate(note).lines.allSatisfy { $0.issue == .unknownWord("午饭") })

        let median = medianDuration(runs: 21) { Calculator.evaluate(note) }

        print("evaluating1000UnknownChineseLines median: \(median)")
        #expect(median < .milliseconds(10))
    }

    /// 反复扫描到词尾会使长行的处理时间随长度平方增长。
    @Test func longPastedLines() {
        let lines = [
            String(repeating: "a", count: 30_000) + " = 5",
            String(repeating: "午", count: 10_000) + " = " + String(repeating: "5 + ", count: 5_000) + "5",
            String(repeating: "x what is ", count: 10_000),
            String(repeating: "美元1元", count: 8_000),
        ]

        for line in lines {
            let median = medianDuration(runs: 5) { Calculator.evaluate(line) }
            print("longPastedLines median: \(median)")
            #expect(median < .milliseconds(6))
        }
    }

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

        print("reEvaluating100LineNoteAfterEdit median: \(median)")
        #expect(median < .microseconds(500))
    }
}
