import Foundation
import SumfoldEngine
import SumfoldLibrary
import Testing

/// 按请求里的 `app_id` 决定返回什么，不用共享的可变状态，测试可以并行跑。只要 session 里装的是它，请求就不会出网。
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let ratesJSON = #"{"base":"USD","timestamp":1796889601,"rates":{"CNY":6.672,"EUR":0.920332}}"#

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let client, let url = request.url,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return }
        let key = components.queryItems?.first { $0.name == "app_id" }?.value ?? ""
        let isLatest = components.host == "openexchangerates.org" && components.path == "/api/latest.json"
        if key == "offline" {
            client.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let (status, body): (Int, String) =
            switch key {
            case "good" where isLatest: (200, Self.ratesJSON)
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
    @Test func decodesTheLatestResponse() async throws {
        let snapshot = try await OpenExchangeRates.latest(apiKey: "good", session: session, now: now)

        #expect(snapshot.fetchedAt == now)
        #expect(snapshot.rates.timestamp == Date(timeIntervalSince1970: 1_796_889_601))
        #expect(snapshot.rates.rates["EUR"] == Decimal(string: "0.920332"))
        #expect(snapshot.response == Data(StubProtocol.ratesJSON.utf8))
    }

    @Test(arguments: [
        ("bad", RatesError.invalidKey), ("plan", .quotaOrPlan), ("busy", .quotaOrPlan), ("offline", .network),
        ("garbage", .badResponse), ("unknown", .badResponse),
    ])
    func mapsFailures(key: String, error: RatesError) async {
        await #expect(throws: error) { try await OpenExchangeRates.latest(apiKey: key, session: session) }
    }

    @Test func cacheRoundTripsTheRawResponse() async throws {
        try await withTemporaryDirectory { directory in
            let cacheDirectory = directory.appending(path: "Caches/app.sumfold.Sumfold")
            let snapshot = try RatesSnapshot(response: Data(StubProtocol.ratesJSON.utf8), fetchedAt: now)

            try RatesCache.save(snapshot, to: cacheDirectory)

            #expect(RatesCache.load(from: cacheDirectory) == snapshot)
            let file = try String(contentsOf: cacheDirectory.appending(path: "rates.json"), encoding: .utf8)
            #expect(file.contains("fetchedAt"))
        }
    }

    @Test func missingOrDamagedCacheLoadsAsNil() async throws {
        try await withTemporaryDirectory { directory in
            #expect(RatesCache.load(from: directory) == nil)

            try write("{\"fetchedAt\":1", to: directory.appending(path: "rates.json"))
            #expect(RatesCache.load(from: directory) == nil)

            try write(#"{"fetchedAt":1,"response":"{\"rates\":{}}"}"#, to: directory.appending(path: "rates.json"))
            #expect(RatesCache.load(from: directory) == nil)
        }
    }

    @Test func refreshPolicy() throws {
        let snapshot = try RatesSnapshot(response: Data(StubProtocol.ratesJSON.utf8), fetchedAt: now)
        let fresh = RatesStatus(snapshot: snapshot)

        #expect(RatesStatus(snapshot: nil).shouldRefresh(atLaunch: false, now: now))
        #expect(fresh.shouldRefresh(atLaunch: true, now: now))
        #expect(!fresh.shouldRefresh(atLaunch: false, now: now.addingTimeInterval(3599)))
        #expect(fresh.shouldRefresh(atLaunch: false, now: now.addingTimeInterval(3600)))

        let failedLater = fresh.applying(.failure(.network), attemptedAt: now.addingTimeInterval(7200))
        #expect(!failedLater.shouldRefresh(atLaunch: false, now: now.addingTimeInterval(7300)))
        #expect(failedLater.shouldRefresh(atLaunch: false, now: now.addingTimeInterval(10_800)))
    }

    private func refreshed(
        _ status: RatesStatus, apiKey: String, cacheDirectory: URL, now: Date
    ) async -> RatesStatus {
        status.committing(
            await RatesStatus.fetch(apiKey: apiKey, session: session, now: now), attemptedAt: now,
            cacheDirectory: cacheDirectory)
    }

    @Test func failedRefreshKeepsTheCachedRates() async throws {
        try await withTemporaryDirectory { directory in
            let status = await refreshed(
                RatesStatus(snapshot: nil), apiKey: "good", cacheDirectory: directory, now: now)

            #expect(status.source == .cached(fetchedAt: now))
            #expect(status.lastError == nil)
            #expect(RatesCache.load(from: directory) == status.snapshot)

            let later = now.addingTimeInterval(3600)
            let failed = await refreshed(status, apiKey: "bad", cacheDirectory: directory, now: later)

            #expect(failed.source == .cached(fetchedAt: now))
            #expect(failed.snapshot == status.snapshot)
            #expect(failed.lastError == .invalidKey)
            #expect(failed.lastAttemptAt == later)
            #expect(RatesCache.load(from: directory)?.fetchedAt == now)

            let recovered = await refreshed(failed, apiKey: "good", cacheDirectory: directory, now: later)
            #expect(recovered.lastError == nil)
            #expect(recovered.source == .cached(fetchedAt: later))
        }
    }

    @Test func unwritableCacheStillUsesTheNewRates() async throws {
        try await withTemporaryDirectory { directory in
            let blocker = directory.appending(path: "file")
            try write("", to: blocker)

            let status = await refreshed(RatesStatus(snapshot: nil), apiKey: "good", cacheDirectory: blocker, now: now)

            #expect(status.source == .cached(fetchedAt: now))
            #expect(status.lastError == .cacheNotSaved)
        }
    }

    @Test(arguments: [
        #"{"timestamp":1796889601,"rates":{}}"#,
        #"{"timestamp":1796889601,"rates":{"USD":1,"CNY":0}}"#,
        #"{"timestamp":1796889601,"rates":{"USD":1,"CNY":-6.672}}"#,
    ])
    func emptyZeroOrNegativeRatesAreRejected(json: String) async throws {
        #expect(throws: RatesError.badResponse) { try RatesSnapshot(response: Data(json.utf8), fetchedAt: now) }

        try await withTemporaryDirectory { directory in
            func cache(_ response: String) throws {
                let file = try JSONSerialization.data(withJSONObject: ["fetchedAt": 1, "response": response])
                try file.write(to: directory.appending(path: "rates.json"))
            }
            try cache(StubProtocol.ratesJSON)
            #expect(RatesCache.load(from: directory) != nil)

            try cache(json)
            #expect(RatesCache.load(from: directory) == nil)
        }
    }

    @Test func builtInWithoutSnapshot() {
        #expect(RatesStatus(snapshot: nil).source == .builtIn)
    }
}
