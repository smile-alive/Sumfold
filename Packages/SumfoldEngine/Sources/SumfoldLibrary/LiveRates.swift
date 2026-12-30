import Foundation
import SumfoldEngine

/// 请求 URL 含有 App ID，错误中不保留原始 URLError。
public enum RatesError: Error, Sendable, Hashable {
    case invalidKey
    case quotaOrPlan
    case network
    case badResponse
    /// 新汇率已生效，但下次启动时无法从缓存恢复这次更新。
    case cacheNotSaved
}

public struct RatesSnapshot: Sendable, Hashable {
    public let provider: RatesProvider
    public let rates: ExchangeRates
    /// 刷新间隔按本机发起请求的时间计算，与供应商的快照时间无关。
    public let fetchedAt: Date
    public let response: Data

    public init(provider: RatesProvider, response: Data, fetchedAt: Date) throws(RatesError) {
        guard String(validating: response, as: UTF8.self) != nil else { throw .badResponse }
        switch provider {
        case .openExchangeRates:
            guard var fiat = try? JSONDecoder().decode(ExchangeRates.self, from: response) else {
                throw .badResponse
            }
            // 旧缓存和新响应都可能带 BTC，不能让它替代 CoinMarketCap 的报价。
            fiat.rates = fiat.rates.filter { Currencies.fiatCodes.contains($0.key) }
            guard fiat.rates.count > 1 else { throw .badResponse }
            rates = fiat
        case .coinMarketCap:
            rates = try CoinMarketCap.decode(response, fetchedAt: fetchedAt)
        }
        self.provider = provider
        self.fetchedAt = fetchedAt
        self.response = response
    }
}

public enum RatesProvider: Sendable {
    case openExchangeRates
    case coinMarketCap

    var keychainAccount: String {
        switch self {
        case .openExchangeRates: "openexchangerates-api-key"
        case .coinMarketCap: "coinmarketcap-api-key"
        }
    }

    var cacheFileName: String {
        switch self {
        case .openExchangeRates: "rates.json"
        case .coinMarketCap: "crypto-rates.json"
        }
    }

    private func request(apiKey: String) -> URLRequest {
        switch self {
        case .openExchangeRates:
            guard let url = URL(string: "https://openexchangerates.org/api/latest.json") else {
                preconditionFailure("Invalid Open Exchange Rates URL")
            }
            let latest = url.appending(queryItems: [URLQueryItem(name: "app_id", value: apiKey)])
            return URLRequest(url: latest, cachePolicy: .reloadIgnoringLocalCacheData)
        case .coinMarketCap:
            return CoinMarketCap.request(apiKey: apiKey)
        }
    }

    /// 解码不能占用主 actor，`RatesFeed` 是从那里调用的。
    @concurrent
    public func latest(
        apiKey: String, session: URLSession, now: Date = .now
    ) async throws(RatesError)
        -> RatesSnapshot
    {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request(apiKey: apiKey))
        } catch {
            throw .network
        }
        guard let http = response as? HTTPURLResponse else { throw .badResponse }
        switch http.statusCode {
        case 200: return try RatesSnapshot(provider: self, response: data, fetchedAt: now)
        case 401: throw .invalidKey
        case 403, 429: throw .quotaOrPlan
        default: throw .badResponse
        }
    }
}

public enum RatesCache {
    private struct File: Codable {
        var fetchedAt: Date
        var response: String
    }

    /// 缓存缺失或无效时返回 nil。
    public static func load(for provider: RatesProvider, from directory: URL) -> RatesSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: directory.appending(path: provider.cacheFileName)),
            let file = try? decoder.decode(File.self, from: data)
        else { return nil }
        return try? RatesSnapshot(provider: provider, response: Data(file.response.utf8), fetchedAt: file.fetchedAt)
    }

    public static func save(_ snapshot: RatesSnapshot, to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let file = File(fetchedAt: snapshot.fetchedAt, response: String(decoding: snapshot.response, as: UTF8.self))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(file).write(to: directory.appending(path: snapshot.provider.cacheFileName), options: .atomic)
    }

    public static func clear(for provider: RatesProvider, from directory: URL) {
        try? FileManager.default.removeItem(at: directory.appending(path: provider.cacheFileName))
    }
}

public struct RatesStatus: Sendable, Hashable {
    public static let refreshInterval: TimeInterval = 60 * 60

    public private(set) var snapshot: RatesSnapshot?
    public private(set) var lastError: RatesError?
    public private(set) var lastAttemptAt: Date?

    public init(snapshot: RatesSnapshot?) {
        self.snapshot = snapshot
    }

    /// 失败后也要等一个刷新周期，避免频繁重试耗尽额度。
    public func shouldRefresh(now: Date) -> Bool {
        guard let latest = [snapshot?.fetchedAt, lastAttemptAt].compactMap({ $0 }).max() else { return true }
        return now.timeIntervalSince(latest) >= Self.refreshInterval
    }

    /// 刷新失败时保留上次成功的快照。
    public func applying(_ result: Result<RatesSnapshot, RatesError>, attemptedAt: Date) -> RatesStatus {
        var status = self
        status.lastAttemptAt = attemptedAt
        switch result {
        case .success(let snapshot):
            status.snapshot = snapshot
            status.lastError = nil
        case .failure(let error):
            status.lastError = error
        }
        return status
    }

    /// 调用方须确认请求仍有效后再提交，避免过期响应覆盖新缓存。
    public static func fetch(
        provider: RatesProvider, apiKey: String, session: URLSession, now: Date = .now
    ) async -> Result<RatesSnapshot, RatesError> {
        do throws(RatesError) {
            return .success(try await provider.latest(apiKey: apiKey, session: session, now: now))
        } catch {
            return .failure(error)
        }
    }

    /// 缓存写入失败时仍使用新汇率，并记录 `.cacheNotSaved`。
    public func committing(
        _ result: Result<RatesSnapshot, RatesError>, attemptedAt: Date, cacheDirectory: URL
    ) -> RatesStatus {
        var status = applying(result, attemptedAt: attemptedAt)
        if case .success(let snapshot) = result {
            do {
                try RatesCache.save(snapshot, to: cacheDirectory)
            } catch {
                status.lastError = .cacheNotSaved
            }
        }
        return status
    }
}
