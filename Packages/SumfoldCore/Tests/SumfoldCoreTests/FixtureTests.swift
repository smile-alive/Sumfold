import Foundation
import SumfoldCore
import Testing

struct FixtureCase: Decodable, Sendable, CustomTestStringConvertible {
    var name: String
    var input: String
    var expected: [String?]?
    var issues: [String?]?
    var expectedTotal: String?
    var totalCannotCalculate: Bool?
    var precision: Int?
    var rates: String?
    /// 缺省和 null 都解码为 nil。只有显式写出 `expectedTotal` 才检查合计。
    var checksTotal: Bool

    var testDescription: String { name }

    static let lineFiles = ["spec", "lines", "operators", "aggregates", "percent", "numbers", "currency"]

    private enum CodingKeys: String, CodingKey {
        case name, input, expected, issues, expectedTotal, totalCannotCalculate, precision, rates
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
        checksTotal = container.contains(.expectedTotal)
    }

    static func load(_ files: [String]) throws -> [FixtureCase] {
        try files.flatMap { try JSONDecoder().decode([FixtureCase].self, from: fixtureData($0)) }
    }

    func evaluate() throws -> Evaluation {
        Calculator.evaluate(input, precision: precision ?? 2, rates: try ratesSnapshot())
    }

    func ratesSnapshot() throws -> ExchangeRates? {
        try rates.map { try JSONDecoder().decode(ExchangeRates.self, from: fixtureData($0)) }
    }

    func expectTotal(_ evaluation: Evaluation) {
        #expect(evaluation.total.fileTotal?.formatted(precision: precision ?? 2) == expectedTotal)
        #expect((evaluation.total == .cannotCalculate) == (totalCannotCalculate ?? false))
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
    // 固定用例数，避免加载器返回空集合时参数化测试误通过。
    @Test func allCasesLoad() throws {
        #expect(try FixtureCase.load(["spec"]).count == 191)
        #expect(try FixtureCase.load(FixtureCase.lineFiles).count == 324)
        #expect(try FixtureCase.load(["totals"]).count == 23)
        // 测试报告按名称区分用例，名称须跨文件唯一。
        let names = try FixtureCase.load(FixtureCase.lineFiles + ["totals"]).map(\.name)
        #expect(Set(names).count == names.count)
    }

    @Test(arguments: try FixtureCase.load(FixtureCase.lineFiles))
    func lineResults(_ fixture: FixtureCase) throws {
        let evaluation = try fixture.evaluate()
        #expect(evaluation.lines.map(\.result) == fixture.expected)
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
