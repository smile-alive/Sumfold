import Foundation
import SumfoldEngine
import Testing

/// Fixtures/*.json 里的一个用例，格式见 Fixtures/README.md。
struct FixtureCase: Decodable, Sendable, CustomTestStringConvertible {
    var name: String
    var input: String
    var expected: [String?]?
    var issues: [String?]?
    var expectedTotal: String?
    /// 账单没有值是因为算不出（合计栏显示「无法计算」），缺省为 false。
    var totalCannotCalculate: Bool?
    var precision: Int?
    var rates: String?
    var symbolPosition: String?
    /// 用例写了 `expectedTotal` 键时检查账单的值；值为 null 表示账单没有值。缺省和 null 解码出来都是 nil，所以单独记下。
    var checksTotal: Bool

    var testDescription: String { name }

    static let lineFiles = ["spec", "lines", "operators", "aggregates", "percent", "numbers", "currency"]

    private enum CodingKeys: String, CodingKey {
        case name, input, expected, issues, expectedTotal, totalCannotCalculate, precision, rates, symbolPosition
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        input = try container.decode(String.self, forKey: .input)
        expected = try container.decodeIfPresent([String?].self, forKey: .expected)
        issues = try container.decodeIfPresent([String?].self, forKey: .issues)
        expectedTotal = try container.decodeIfPresent(String.self, forKey: .expectedTotal)
        totalCannotCalculate = try container.decodeIfPresent(Bool.self, forKey: .totalCannotCalculate)
        precision = try container.decodeIfPresent(Int.self, forKey: .precision)
        rates = try container.decodeIfPresent(String.self, forKey: .rates)
        symbolPosition = try container.decodeIfPresent(String.self, forKey: .symbolPosition)
        checksTotal = container.contains(.expectedTotal)
    }

    static func load(_ files: [String]) throws -> [FixtureCase] {
        try files.flatMap { try JSONDecoder().decode([FixtureCase].self, from: fixtureData($0)) }
    }

    func evaluate() throws -> Evaluation {
        let snapshot = try rates.map { try JSONDecoder().decode(ExchangeRates.self, from: fixtureData($0)) }
        return Calculator.evaluate(
            input, precision: precision ?? 2, rates: snapshot,
            symbolPosition: symbolPosition == "after" ? .after : .before)
    }

    func expectTotal(_ evaluation: Evaluation) {
        #expect(evaluation.total?.result == expectedTotal)
        #expect(evaluation.totalCannotCalculate == (totalCannotCalculate ?? false))
    }
}

private struct MissingFixture: Error {
    var name: String
}

private func fixtureData(_ name: String) throws -> Data {
    guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
        throw MissingFixture(name: name)
    }
    return try Data(contentsOf: url)
}

/// README 里 `issues` 字段的写法。
func describe(_ issue: LineIssue?) -> String? {
    switch issue {
    case nil: nil
    case .cannotCalculate: "cannotCalculate"
    case .unknownWord(let word): "unknownWord:\(word)"
    case .nameIsReserved(let name): "nameIsReserved:\(name)"
    case .nameStartsWithDigit(let name): "nameStartsWithDigit:\(name)"
    case .sumMixesNumbers(let line): "sumMixesNumbers:\(line)"
    }
}

struct FixtureTests {
    // 加载器什么都没读到时，参数化测试会全部通过，所以钉住用例数。spec.json 是计算规则规范 docs/rules.md 第 13 节用例表的
    // 185 行，显示格式的 7 行各多一例符号在后。
    @Test func allCasesLoad() throws {
        #expect(try FixtureCase.load(["spec"]).count == 192)
        #expect(try FixtureCase.load(FixtureCase.lineFiles).count == 323)
        #expect(try FixtureCase.load(["totals"]).count == 23)
        // README 约定 name 在全部文件内唯一，测试报告按它区分用例。
        let names = try FixtureCase.load(FixtureCase.lineFiles + ["totals"]).map(\.name)
        #expect(Set(names).count == names.count)
    }

    @Test(arguments: try FixtureCase.load(FixtureCase.lineFiles))
    func lineResults(_ fixture: FixtureCase) throws {
        let evaluation = try fixture.evaluate()
        #expect(evaluation.lines.map(\.result) == fixture.expected)
        // 没写 `issues` 的用例，每一行都不该有提示。
        #expect(
            evaluation.lines.map { describe($0.issue) }
                == fixture.issues ?? Array(repeating: nil, count: evaluation.lines.count))
        if fixture.checksTotal { fixture.expectTotal(evaluation) }
    }

    @Test(arguments: try FixtureCase.load(["totals"]))
    func fileTotal(_ fixture: FixtureCase) throws {
        fixture.expectTotal(try fixture.evaluate())
    }
}
