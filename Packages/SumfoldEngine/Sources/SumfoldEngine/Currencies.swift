import Foundation

package enum Cryptocurrency: String, CaseIterable, Sendable {
    case btc = "BTC"
    case eth = "ETH"
    case usdt = "USDT"
    case usdc = "USDC"
    case sol = "SOL"
    case bnb = "BNB"
    case xrp = "XRP"
    case doge = "DOGE"

    fileprivate var chineseNames: [String] {
        switch self {
        case .btc: ["比特币"]
        case .eth: ["以太坊", "以太币"]
        case .usdt: ["泰达币"]
        case .usdc: ["美元币"]
        case .sol: ["索拉纳"]
        case .bnb: ["币安币"]
        case .xrp: ["瑞波币"]
        case .doge: ["狗狗币"]
        }
    }
}

struct Currency: Sendable {
    let code: String
    /// 只有前置符号与数字之间允许多个空白。
    let symbols: [String]
    let chinese: [String]
    /// 区分大小写，词间空格匹配一段空白。
    let english: [String]
    /// 小写和混合大小写的代码只在数字后或 `in` 右侧生效。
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

    var spellings: [String] { symbols + chinese + english }
}

package enum Currencies {
    /// 固定常用中文名，避免 macOS 更新译名后改变旧账单的含义。
    private static let fiatTable: [Currency] = [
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
    ]

    static let table =
        fiatTable
        + Cryptocurrency.allCases.map { currency in
            Currency(currency.rawValue, chinese: currency.chineseNames, lowercase: [currency.rawValue.lowercased()])
        }

    private static let standardCodes = Locale.Currency.isoCurrencies.map(\.identifier) + ["GGP", "IMP", "JEP"]
    package static let fiatCodes = Set(standardCodes).subtracting(notMoney).subtracting(
        Cryptocurrency.allCases.map(\.rawValue))
    static let codes = standardCodes + Cryptocurrency.allCases.map(\.rawValue)

    /// 其余币种只取纯汉字名称，排除含年份或括号的旧币和变体。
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

    /// 将黄金、银等常用词留作变量名。
    private static let notMoney: Set = [
        "XAG", "XAU", "XPD", "XPT", "XTS", "XXX", "XDR", "XBA", "XBB", "XBC", "XBD", "XEU", "XFO", "XFU", "XRE",
        "XSU", "XUA",
    ]

    /// 只对 `lowercase` 中的写法忽略大小写，保留 `all`、`top`、`try` 等变量名。
    static let lowercaseCodes: [String: String] = Dictionary(
        table.flatMap { currency in currency.lowercase.map { ($0, currency.code) } },
        uniquingKeysWith: { first, _ in first })

    /// 别名不能与货币代码重名，否则会覆盖原有映射。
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
                if !(3...4).contains(spelling.utf8.count) || !spelling.utf8.allSatisfy({ $0 &- 0x61 < 26 }) {
                    found.append("\(spelling): 小写代码要写成三个或四个小写字母")
                }
                if let other = lowercaseOwners.updateValue(currency.code, forKey: spelling) {
                    found.append("\(spelling): \(other), \(currency.code)")
                }
            }
        }
        return found
    }

    static func digits(_ code: String) -> (maximum: Int, minimum: Int) {
        if Cryptocurrency(rawValue: code) != nil { return (8, 2) }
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
