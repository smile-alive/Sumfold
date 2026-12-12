import Foundation

/// 币种的全部数据：认得出哪些写法，显示成什么样，保留几位小数。规则见 docs/rules.md 2.2。
/// 识别和显示共用 `symbols`，加一个符号两边同时生效。全角 `￥` 在扫描前已换成 `¥`，不在这里。
enum Currencies {
    /// 大写代码：全部 ISO 4217 代码，加上 Open Exchange Rates 的法币 rates 里不在 ISO 4217 的几个，`1 BTC in USD` 要能算。
    static let codes = Locale.Currency.isoCurrencies.map(\.identifier) + ["BTC", "GGP", "IMP", "JEP"]

    /// 货币符号，既用来识别，也用来显示。不在这里的代码显示成 `100.00 AED`，日元另见 `CurrencyFormat`。
    static let symbols: [String: String] = [
        "USD": "$", "EUR": "€", "CNY": "¥", "GBP": "£", "KRW": "₩", "INR": "₹", "RUB": "₽", "THB": "฿",
        "HKD": "HK$", "TWD": "NT$", "AUD": "A$", "CAD": "C$", "SGD": "S$",
    ]

    /// 系统中文名和符号之外的写法：英文名和中文口语叫法。区分大小写。
    static let names: [(code: String, words: [String])] = [
        ("USD", ["美金", "dollar", "dollars"]),
        ("EUR", ["euro", "euros"]),
        ("CNY", ["元", "RMB", "yuan", "yuans", "Chinese Yuan", "Chinese Yuans"]),
        ("JPY", ["円", "yen"]),
        ("INR", ["卢比"]),
        ("RUB", ["卢布"]),
        ("HKD", ["港币"]),
        ("TWD", ["台币"]),
        ("AUD", ["澳元"]),
        ("CAD", ["加元"]),
        ("SGD", ["新币"]),
        ("BTC", ["比特币"]),
    ]

    /// 系统的简体中文币种名（`美元`、`阿联酋迪拉姆`）。只收纯汉字的名字：带年份或括号的是旧币和同一币种的变体
    /// （`人民币（离岸）`），括号还会和算式冲突。
    static let chineseNames: [(name: String, code: String)] = {
        let chinese = Locale(identifier: "zh_Hans")
        return Locale.Currency.isoCurrencies.map(\.identifier).compactMap { code in
            guard !notMoney.contains(code), let name = chinese.localizedString(forCurrencyCode: code),
                name.unicodeScalars.allSatisfy(\.properties.isIdeographic)
            else { return nil }
            return (name, code)
        }
    }()

    /// 贵金属、测试和记账单位不是钱，不收它们的中文名：`黄金`、`银` 这类常用词留给变量。
    private static let notMoney: Set = [
        "XAG", "XAU", "XPD", "XPT", "XTS", "XXX", "XDR", "XBA", "XBB", "XBC", "XBD", "XEU", "XFO", "XFU", "XRE",
        "XSU", "XUA",
    ]

    /// 小写和混合大小写只认这份常用清单，`all`、`top`、`try` 这类词不在里面，永远是词。键是小写。
    static let lowercaseCodes: [String: String] = [
        "usd": "USD", "eur": "EUR", "cny": "CNY", "rmb": "CNY", "jpy": "JPY", "gbp": "GBP", "hkd": "HKD", "twd": "TWD",
        "krw": "KRW", "aud": "AUD", "cad": "CAD", "sgd": "SGD", "chf": "CHF", "nzd": "NZD", "thb": "THB", "myr": "MYR",
        "inr": "INR", "btc": "BTC",
    ]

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
