import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

/// 按请求中的密钥返回本地响应，避免并行测试共享可变状态。
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let ratesJSON = #"{"base":"USD","timestamp":1796889601,"rates":{"CNY":6.672,"EUR":0.920332}}"#
    static let cryptoJSON = """
        {"status":{"error_code":"0","credit_count":1},"data":[
          {"id":1,"symbol":"BTC","quotes":[{"symbol":"USD","price":50000}]},
          {"id":1027,"symbol":"ETH","quotes":[{"symbol":"USD","price":2000}]},
          {"id":825,"symbol":"USDT","quotes":[{"symbol":"USD","price":0.8}]},
          {"id":3408,"symbol":"USDC","quotes":[{"symbol":"USD","price":1}]},
          {"id":5426,"symbol":"SOL","quotes":[{"symbol":"USD","price":125}]},
          {"id":1839,"symbol":"BNB","quotes":[{"symbol":"USD","price":625}]},
          {"id":52,"symbol":"XRP","quotes":[{"symbol":"USD","price":2}]},
          {"id":74,"symbol":"DOGE","quotes":[{"symbol":"USD","price":0.1}]}
        ]}
        """

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let client, let url = request.url,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return }
        let key =
            request.value(forHTTPHeaderField: "X-CMC_PRO_API_KEY")
            ?? components.queryItems?.first { $0.name == "app_id" }?.value ?? ""
        let isLatest = components.host == "openexchangerates.org" && components.path == "/api/latest.json"
        let isCrypto =
            components.host == "pro-api.coinmarketcap.com" && components.path == "/v2/simple/price"
            && components.queryItems == [
                URLQueryItem(name: "id", value: "1,52,74,825,1027,1839,3408,5426"),
                URLQueryItem(name: "convert", value: "USD"),
            ]
        if key == "offline" {
            client.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let (status, body): (Int, String) =
            switch key {
            case "good" where isLatest: (200, Self.ratesJSON)
            case "crypto" where isCrypto: (200, Self.cryptoJSON)
            case "bad": (401, #"{"error":true,"status":401,"message":"invalid_app_id","description":"x"}"#)
            case "plan": (403, #"{"error":true,"status":403,"message":"not_allowed","description":"x"}"#)
            case "busy": (429, #"{"error":true,"status":429,"message":"access_restricted","description":"x"}"#)
            case "garbage": (200, "<html>maintenance</html>")
            default: (404, #"{"error":true,"status":404,"message":"not_found","description":"x"}"#)
            }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

private let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return URLSession(configuration: configuration)
}()

private let now = Date(timeIntervalSince1970: 1_800_000_000)

struct LiveRatesTests {
    @Test func combinesOnlyCoinMarketCapQuotesWithFiatRates() async throws {
        let original = #"{"base":"USD","timestamp":1796889601,"rates":{"CNY":7,"BTC":1,"ETH":1,"USDT":1,"XAU":2}}"#
        let fiat = try RatesSnapshot(provider: .openExchangeRates, response: Data(original.utf8), fetchedAt: now)
        let crypto = try await RatesProvider.coinMarketCap.latest(apiKey: "crypto", session: session, now: now)
        #expect(fiat.rates.rates == ["USD": 1, "CNY": 7])
        #expect(crypto.rates.rates.count == 8)
        #expect(crypto.rates.rates["BTC"] == Decimal(string: "0.00002"))
        let rates = ExchangeRates.combined(fiat: fiat, crypto: crypto)
        #expect(rates.convert(1, from: "BTC", to: "USD") == 50_000)
        #expect(rates.convert(1, from: "ETH", to: "CNY") == 14_000)
        #expect(rates.convert(1, from: "BTC", to: "ETH") == 25)
        #expect(rates.convert(4, from: "USDC", to: "USDT") == 5)
        #expect(rates.convert(1, from: "SOL", to: "DOGE") == 1250)
        #expect(ExchangeRates.combined(fiat: fiat, crypto: nil).convert(1, from: "BTC", to: "USD") == nil)
        let cryptoOnly = ExchangeRates.combined(fiat: nil, crypto: crypto)
        #expect(cryptoOnly.rates["CNY"] == ExchangeRates.builtIn.rates["CNY"])
        #expect(cryptoOnly.convert(1, from: "BTC", to: "USD") == 50_000)
    }

    @Test(arguments: [
        (#""error_code":"0""#, #""error_code":1001"#),
        (#""id":1,"symbol":"BTC""#, #""id":1027,"symbol":"ETH""#),
        (#""BTC""#, #""ETH""#), (#""USD""#, #""EUR""#), ("50000", "0"), ("50000", "-1"),
    ])
    func rejectsCorruptCryptoQuotes(field: String, replacement: String) {
        let json = StubProtocol.cryptoJSON.replacingOccurrences(of: field, with: replacement)
        #expect(throws: RatesError.badResponse) {
            try RatesSnapshot(provider: .coinMarketCap, response: Data(json.utf8), fetchedAt: now)
        }
    }

    @Test func acceptsPartialCoinMarketCapQuotesAndIgnoresUnknownIDs() throws {
        let missingBTC = StubProtocol.cryptoJSON.replacingOccurrences(
            of: #"{"id":1,"symbol":"BTC","quotes":[{"symbol":"USD","price":50000}]},"#, with: "")
        let partial = try RatesSnapshot(provider: .coinMarketCap, response: Data(missingBTC.utf8), fetchedAt: now)
        #expect(partial.rates.rates.count == 7)
        #expect(partial.rates.rates["BTC"] == nil)
        #expect(partial.rates.rates["ETH"] == Decimal(string: "0.0005"))

        let unknownID = StubProtocol.cryptoJSON.replacingOccurrences(of: #""id":1,"#, with: #""id":99,"#)
        let filtered = try RatesSnapshot(provider: .coinMarketCap, response: Data(unknownID.utf8), fetchedAt: now)
        #expect(filtered.rates.rates.count == 7)
        #expect(filtered.rates.rates["BTC"] == nil)
    }

    @MainActor
    @Test func feedsRefreshIndependentlyAndIgnoreDisabledCredentials() async throws {
        try await withTemporaryDirectory { directory in
            let service = "app.sumfold.tests.\(UUID().uuidString)"
            let fiatStore = APIKeyStore(service: service, provider: .openExchangeRates)
            let cryptoStore = APIKeyStore(service: service, provider: .coinMarketCap)
            defer {
                try? fiatStore.delete()
                try? cryptoStore.delete()
            }
            try fiatStore.save("good")
            try cryptoStore.save("crypto")
            let old = try RatesSnapshot(
                provider: .openExchangeRates, response: Data(StubProtocol.ratesJSON.utf8),
                fetchedAt: .now.addingTimeInterval(-3600))
            try RatesCache.save(old, to: directory)
            let fresh = try RatesSnapshot(
                provider: .coinMarketCap, response: Data(StubProtocol.cryptoJSON.utf8), fetchedAt: .now)
            try RatesCache.save(fresh, to: directory)

            @MainActor func feed(_ provider: RatesProvider) -> RatesFeed {
                RatesFeed(provider: provider, service: service, cacheDirectory: directory, session: session)
            }
            let fiat = feed(.openExchangeRates)
            let crypto = feed(.coinMarketCap)
            fiat.refreshIfNeeded()
            let request = try #require(fiat.refreshTask)
            fiat.refreshIfNeeded()
            #expect(fiat.refreshTask == request)
            crypto.refreshIfNeeded()
            #expect(!crypto.isRefreshing)
            #expect(crypto.snapshot?.rates.rates == fresh.rates.rates)
            await request.value
            #expect(fiat.snapshot?.fetchedAt != old.fetchedAt)
            #expect(fiat.status.lastError == nil)
            #expect(feed(.openExchangeRates).snapshot?.rates.rates == old.rates.rates)

            let saved = crypto.snapshot
            try crypto.saveAPIKey("offline")
            await crypto.refreshTask?.value
            #expect(crypto.status.lastError == .network)
            #expect(crypto.snapshot == saved)
            #expect(feed(.coinMarketCap).snapshot == saved)
            crypto.refreshIfNeeded()
            #expect(!crypto.isRefreshing)
            try crypto.saveAPIKey("crypto")
            let pending = try #require(crypto.refreshTask)
            try crypto.saveAPIKey("")
            await pending.value
            #expect(crypto.snapshot == nil)
            #expect(feed(.coinMarketCap).snapshot == nil)
            #expect(RatesCache.load(for: .coinMarketCap, from: directory) == nil)
            #expect(fiat.snapshot != nil)
            #expect(try fiatStore.read() == "good")
        }
    }

    @MainActor
    @Test(arguments: [RatesProvider.openExchangeRates, .coinMarketCap])
    func apiKeyAvailabilityFollowsSavedCredentials(_ provider: RatesProvider) async throws {
        try await withTemporaryDirectory { directory in
            let service = "app.sumfold.tests.\(UUID().uuidString)"
            let store = APIKeyStore(service: service, provider: provider)
            defer { try? store.delete() }
            let feed = RatesFeed(provider: provider, service: service, cacheDirectory: directory, session: session)
            #expect(!feed.hasUsableAPIKey)

            try feed.saveAPIKey("bad")
            await feed.refreshTask?.value
            #expect(feed.status.lastError == .invalidKey)
            #expect(!feed.hasUsableAPIKey)

            try feed.saveAPIKey(provider == .openExchangeRates ? "good" : "crypto")
            #expect(feed.hasUsableAPIKey)
            #expect(feed.status.lastError == nil)
            await feed.refreshTask?.value
            let snapshot = try #require(feed.snapshot)
            #expect(feed.hasUsableAPIKey)

            for key in ["offline", "busy", "plan", "garbage"] {
                try feed.saveAPIKey(key)
                await feed.refreshTask?.value
                #expect(feed.status.lastError != nil)
                #expect(feed.hasUsableAPIKey)
                #expect(feed.snapshot == snapshot)
            }

            try feed.saveAPIKey("")
            #expect(!feed.hasUsableAPIKey)
            #expect(feed.status.lastError == nil)
            #expect(!feed.isRefreshing)
        }
    }

    @Test func decodesTheLatestResponse() async throws {
        let snapshot = try await RatesProvider.openExchangeRates.latest(apiKey: "good", session: session, now: now)

        #expect(snapshot.fetchedAt == now)
        #expect(snapshot.rates.timestamp == Date(timeIntervalSince1970: 1_796_889_601))
        #expect(snapshot.rates.rates["USD"] == 1)
        #expect(snapshot.rates.rates["EUR"] == Decimal(string: "0.920332"))
        #expect(snapshot.response == Data(StubProtocol.ratesJSON.utf8))
    }

    @Test(arguments: [
        #"{"base":"USD","timestamp":1796889601,"rates":{"EUR":0.8,"BTC":0.00002}}"#,
        #"{"base":"EUR","timestamp":1796889601,"rates":{"USD":1.25,"BTC":0.000025}}"#,
        #"{"base":"BTC","timestamp":1796889601,"rates":{"USD":50000,"EUR":40000}}"#,
    ])
    func normalizesFiatAndBitcoinQuotesToUSD(json: String) throws {
        let rates = try JSONDecoder().decode(ExchangeRates.self, from: Data(json.utf8))

        #expect(rates.rates["USD"] == 1)
        #expect(rates.rates["EUR"] == Decimal(string: "0.8"))
        #expect(rates.rates["BTC"] == Decimal(string: "0.00002"))
        #expect(rates.convert(1, from: "BTC", to: "EUR") == 40_000)
        #expect(rates.convert(40, from: "EUR", to: "BTC") == Decimal(string: "0.001"))
        #expect(rates.convert(100, from: "USD", to: "EUR") == 80)
        #expect(rates.convert(1, from: "BTC", to: "JPY") == nil)
    }

    @Test(arguments: [
        ("bad", RatesError.invalidKey), ("plan", .quotaOrPlan), ("busy", .quotaOrPlan), ("offline", .network),
        ("garbage", .badResponse), ("unknown", .badResponse),
    ])
    func mapsFailures(key: String, error: RatesError) async {
        await #expect(throws: error) { try await RatesProvider.openExchangeRates.latest(apiKey: key, session: session) }
    }

    @Test func damagedCryptoCacheNeverRestoresBitcoinFromFiatCache() async throws {
        try await withTemporaryDirectory { directory in
            let data = #"{"base":"USD","timestamp":1796889601,"rates":{"CNY":7,"BTC":0.00002}}"#
            let legacy = try RatesSnapshot(provider: .openExchangeRates, response: Data(data.utf8), fetchedAt: now)
            try RatesCache.save(legacy, to: directory)
            try write("{}", to: directory.appending(path: "crypto-rates.json"))

            let fiat = RatesCache.load(for: .openExchangeRates, from: directory)
            let crypto = RatesCache.load(for: .coinMarketCap, from: directory)
            #expect(crypto == nil)
            let rates = ExchangeRates.combined(fiat: fiat, crypto: crypto)
            #expect(rates.convert(1, from: "USD", to: "CNY") == 7)
            #expect(rates.convert(1, from: "BTC", to: "CNY") == nil)
        }
    }

    @Test func cacheRoundTripsTheRawResponse() async throws {
        try await withTemporaryDirectory { directory in
            let cacheDirectory = directory.appending(path: "Caches/app.sumfold.Sumfold")
            let snapshot = try RatesSnapshot(
                provider: .openExchangeRates, response: Data(StubProtocol.ratesJSON.utf8), fetchedAt: now)

            try RatesCache.save(snapshot, to: cacheDirectory)

            #expect(RatesCache.load(for: .openExchangeRates, from: cacheDirectory) == snapshot)
            let file = try String(contentsOf: cacheDirectory.appending(path: "rates.json"), encoding: .utf8)
            #expect(file.contains("fetchedAt"))
        }
    }

    @Test func missingOrDamagedCacheLoadsAsNil() async throws {
        try await withTemporaryDirectory { directory in
            #expect(RatesCache.load(for: .openExchangeRates, from: directory) == nil)

            try write("{\"fetchedAt\":1", to: directory.appending(path: "rates.json"))
            #expect(RatesCache.load(for: .openExchangeRates, from: directory) == nil)

            try write(#"{"fetchedAt":1,"response":"{\"rates\":{}}"}"#, to: directory.appending(path: "rates.json"))
            #expect(RatesCache.load(for: .openExchangeRates, from: directory) == nil)
        }
    }

    @Test func coldStartReusesCachedRatesForOneHour() async throws {
        try await withTemporaryDirectory { directory in
            let empty = RatesStatus(snapshot: RatesCache.load(for: .openExchangeRates, from: directory))
            #expect(empty.shouldRefresh(now: now))

            let snapshot = try RatesSnapshot(
                provider: .openExchangeRates, response: Data(StubProtocol.ratesJSON.utf8), fetchedAt: now)
            try RatesCache.save(snapshot, to: directory)
            let restored = RatesStatus(snapshot: RatesCache.load(for: .openExchangeRates, from: directory))
            #expect(!restored.shouldRefresh(now: now.addingTimeInterval(3599)))
            #expect(restored.shouldRefresh(now: now.addingTimeInterval(3600)))
        }
    }

    @Test func failedRefreshDelaysNextAttemptByOneHour() throws {
        let snapshot = try RatesSnapshot(
            provider: .openExchangeRates, response: Data(StubProtocol.ratesJSON.utf8), fetchedAt: now)
        let fresh = RatesStatus(snapshot: snapshot)
        let failedLater = fresh.applying(.failure(.network), attemptedAt: now.addingTimeInterval(7200))
        #expect(!failedLater.shouldRefresh(now: now.addingTimeInterval(10_799)))
        #expect(failedLater.shouldRefresh(now: now.addingTimeInterval(10_800)))
    }

    private func refreshed(
        _ status: RatesStatus, apiKey: String, cacheDirectory: URL, now: Date
    ) async -> RatesStatus {
        status.committing(
            await RatesStatus.fetch(provider: .openExchangeRates, apiKey: apiKey, session: session, now: now),
            attemptedAt: now,
            cacheDirectory: cacheDirectory)
    }

    @Test func failedRefreshKeepsTheCachedRates() async throws {
        try await withTemporaryDirectory { directory in
            let status = await refreshed(
                RatesStatus(snapshot: nil), apiKey: "good", cacheDirectory: directory, now: now)

            #expect(status.snapshot?.fetchedAt == now)
            #expect(status.lastError == nil)
            #expect(RatesCache.load(for: .openExchangeRates, from: directory) == status.snapshot)

            let later = now.addingTimeInterval(3600)
            let failed = await refreshed(status, apiKey: "bad", cacheDirectory: directory, now: later)

            #expect(failed.snapshot?.fetchedAt == now)
            #expect(failed.snapshot == status.snapshot)
            #expect(failed.lastError == .invalidKey)
            #expect(failed.lastAttemptAt == later)
            #expect(RatesCache.load(for: .openExchangeRates, from: directory)?.fetchedAt == now)

            let recovered = await refreshed(failed, apiKey: "good", cacheDirectory: directory, now: later)
            #expect(recovered.lastError == nil)
            #expect(recovered.snapshot?.fetchedAt == later)
        }
    }

    @Test func unwritableCacheStillUsesTheNewRates() async throws {
        try await withTemporaryDirectory { directory in
            let blocker = directory.appending(path: "file")
            try write("", to: blocker)

            let status = await refreshed(RatesStatus(snapshot: nil), apiKey: "good", cacheDirectory: blocker, now: now)

            #expect(status.snapshot?.fetchedAt == now)
            #expect(status.lastError == .cacheNotSaved)
        }
    }

    @Test(arguments: [
        #"{"base":"USD","timestamp":1796889601,"rates":{}}"#,
        #"{"base":"USD","timestamp":1796889601,"rates":{"USD":1,"CNY":0}}"#,
        #"{"base":"USD","timestamp":1796889601,"rates":{"USD":1,"CNY":-6.672}}"#,
        #"{"base":"USD","timestamp":1796889601,"rates":{"USD":2,"CNY":6.672}}"#,
        #"{"base":"USD","timestamp":1796889601,"rates":{"BTC":"NaN"}}"#,
        #"{"base":"EUR","timestamp":1796889601,"rates":{"EUR":2,"USD":1.25}}"#,
        #"{"base":"EUR","timestamp":1796889601,"rates":{"CNY":8}}"#,
        #"{"base":"BTC","timestamp":1796889601,"rates":{"USD":0}}"#,
        #"{"base":"EUR","timestamp":1796889601,"rates":{"USD":1e-120,"CNY":1e120}}"#,
        #"{"base":"BTC","timestamp":1796889601,"rates":{"USD":1e120,"CNY":1e-120}}"#,
        #"{"base":"","timestamp":1796889601,"rates":{"USD":1,"CNY":6.672}}"#,
        #"{"timestamp":1796889601,"rates":{"USD":1,"CNY":6.672}}"#,
    ])
    func invalidSnapshotsAreRejected(json: String) async throws {
        #expect(throws: RatesError.badResponse) {
            try RatesSnapshot(provider: .openExchangeRates, response: Data(json.utf8), fetchedAt: now)
        }

        try await withTemporaryDirectory { directory in
            func cache(_ response: String) throws {
                let file = try JSONSerialization.data(withJSONObject: ["fetchedAt": 1, "response": response])
                try file.write(to: directory.appending(path: "rates.json"))
            }
            try cache(StubProtocol.ratesJSON)
            #expect(RatesCache.load(for: .openExchangeRates, from: directory) != nil)

            try cache(json)
            #expect(RatesCache.load(for: .openExchangeRates, from: directory) == nil)
        }
    }
}
