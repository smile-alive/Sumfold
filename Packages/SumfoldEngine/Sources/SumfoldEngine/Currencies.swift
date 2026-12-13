import Foundation

/// 一个币种在输入里的写法。结果只显示代码，见 docs/rules.md 2.2。
struct Currency: Sendable {
    let code: String
    /// 能写在数字前后，后面可以隔任意空白。
    let symbols: [String]
    let chinese: [String]
    /// 区分大小写。词条里的空格匹配任意一段空白。
    let english: [String]
    /// 小写和混合大小写也认的三个字母，只能写在数字后面。大写本来就按代码认。
    let lowercase: [String]

    init(
        _ code: String, symbols: [String] = [], chinese: [String] = [], english: [String] = [],
        lowercase: [String] = []
    ) {
        self.code = code
        self.symbols = symbols
        self.chinese = chinese
        self.english = english
        self.lowercase = lowercase
    }

    /// 前缀树里收的写法，小写代码另由 `Lexer.lowercaseCode` 认。
    var spellings: [String] { symbols + chinese + english }
}

/// 币种的全部数据：认得出哪些写法，保留几位小数。全角 `￥` 在扫描前已换成 `¥`，不在这里。
enum Currencies {
    /// 常用币种的写法，一行一个币种。中文名写死在这里，不随 macOS 的译名变化，旧账单的结果才不会因为系统升级而变。
    /// 同一个写法不能指向两个币种，也不能和别的币种的代码相同；debug 构建在建前缀树时检查，写错就停下，见 `tableProblems`。
    static let table: [Currency] = [
        Currency(
            "CNY", symbols: ["¥"], chinese: ["人民币", "元"],
            english: ["RMB", "yuan", "yuans", "Chinese Yuan", "Chinese Yuans"], lowercase: ["cny", "rmb"]),
        Currency("USD", symbols: ["$"], chinese: ["美元", "美金"], english: ["dollar", "dollars"], lowercase: ["usd"]),
        Currency("EUR", symbols: ["€"], chinese: ["欧元"], english: ["euro", "euros"], lowercase: ["eur"]),
        Currency("JPY", chinese: ["日元", "円"], english: ["yen"], lowercase: ["jpy"]),
        Currency("GBP", symbols: ["£"], chinese: ["英镑"], lowercase: ["gbp"]),
        Currency("HKD", symbols: ["HK$"], chinese: ["港元", "港币"], lowercase: ["hkd"]),
        Currency("TWD", symbols: ["NT$"], chinese: ["新台币", "台币"], lowercase: ["twd"]),
        Currency("KRW", symbols: ["₩"], chinese: ["韩元"], lowercase: ["krw"]),
        Currency("AUD", symbols: ["A$"], chinese: ["澳大利亚元", "澳元"], lowercase: ["aud"]),
        Currency("CAD", symbols: ["C$"], chinese: ["加拿大元", "加元"], lowercase: ["cad"]),
        Currency("SGD", symbols: ["S$"], chinese: ["新加坡元", "新币"], lowercase: ["sgd"]),
        Currency("CHF", chinese: ["瑞士法郎"], lowercase: ["chf"]),
        Currency("NZD", chinese: ["新西兰元"], lowercase: ["nzd"]),
        Currency("THB", symbols: ["฿"], chinese: ["泰铢"], lowercase: ["thb"]),
        Currency("MYR", chinese: ["马来西亚林吉特"], lowercase: ["myr"]),
        Currency("INR", symbols: ["₹"], chinese: ["印度卢比", "卢比"], lowercase: ["inr"]),
        Currency("RUB", symbols: ["₽"], chinese: ["俄罗斯卢布", "卢布"]),
        Currency("BTC", chinese: ["比特币"], lowercase: ["btc"]),
    ]

    /// 全部 ISO 4217 大写代码，加上 Open Exchange Rates 汇率表里不在 ISO 4217 中的几个代码，让 `1 BTC in USD` 也能计算。
    static let codes = Locale.Currency.isoCurrencies.map(\.identifier) + ["BTC", "GGP", "IMP", "JEP"]

    /// 表里没有的币种用 macOS 的简体中文名，如 `阿联酋迪拉姆`。只收纯汉字的名字，因为带年份或括号的是旧币或同一币种的变体，
    /// 如 `人民币（离岸）`，且括号会和算式冲突。系统的名字和表里的写法相同时以表为准。
    static let systemChineseNames: [(name: String, code: String)] = {
        let chinese = Locale(identifier: "zh_Hans")
        let listed = Set(table.map(\.code))
        return Locale.Currency.isoCurrencies.map(\.identifier).compactMap { code in
            guard !listed.contains(code), !notMoney.contains(code),
                let name = chinese.localizedString(forCurrencyCode: code),
                name.unicodeScalars.allSatisfy(\.properties.isIdeographic)
            else { return nil }
            return (name, code)
        }
    }()

    /// 贵金属、测试和记账单位不是钱，不收它们的中文名。`黄金`、`银` 这类常用词留给变量。
    private static let notMoney: Set = [
        "XAG", "XAU", "XPD", "XPT", "XTS", "XXX", "XDR", "XBA", "XBB", "XBC", "XBD", "XEU", "XFO", "XFU", "XRE",
        "XSU", "XUA",
    ]

    /// 键是小写。不在表里的词如 `all`、`top`、`try` 永远是词，不是币种 ALL、TOP、TRY。
    static let lowercaseCodes: [String: String] = Dictionary(
        table.flatMap { currency in currency.lowercase.map { ($0, currency.code) } },
        uniquingKeysWith: { first, _ in first })

    /// 表里写错的地方，如 `"元: CNY, JPY"`。和某个代码相同的写法也算重复，因为前缀树里后写入的会盖掉先写入的。
    static var tableProblems: [String] {
        var owners = Dictionary(codes.map { ($0, $0) }, uniquingKeysWith: { first, _ in first })
        var lowercaseOwners: [String: String] = [:]
        var found: [String] = []
        for currency in table {
            for spelling in currency.spellings {
                if let other = owners.updateValue(currency.code, forKey: spelling) {
                    found.append("\(spelling): \(other), \(currency.code)")
                }
            }
            for spelling in currency.lowercase {
                if spelling.utf8.count != 3 || !spelling.utf8.allSatisfy({ $0 &- 0x61 < 26 }) {
                    found.append("\(spelling): 小写代码要写成三个小写字母")
                }
                if let other = lowercaseOwners.updateValue(currency.code, forKey: spelling) {
                    found.append("\(spelling): \(other), \(currency.code)")
                }
            }
        }
        return found
    }

    /// 最多几位小数和至少补足到几位。ISO 4217 的币种两者相同，总是补足；BTC 不在 ISO 4217 里，最多 8 位、至少 2 位，
    /// 去掉末尾的零。不在下面三张表里的代码按 2 位。
    static func digits(_ code: String) -> (maximum: Int, minimum: Int) {
        if code == "BTC" { return (8, 2) }
        if noMinorUnits.contains(code) { return (0, 0) }
        if threeMinorUnits.contains(code) { return (3, 3) }
        if fourMinorUnits.contains(code) { return (4, 4) }
        return (2, 2)
    }

    private static let noMinorUnits: Set = [
        "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX", "UYI", "VND", "VUV", "XAF", "XOF",
        "XPF",
    ]
    private static let threeMinorUnits: Set = ["BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND"]
    private static let fourMinorUnits: Set = ["CLF", "UYW"]
}
