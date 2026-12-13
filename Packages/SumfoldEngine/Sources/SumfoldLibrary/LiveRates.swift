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
    public let rates: ExchangeRates
    /// 刷新间隔按本机发起请求的时间计算，与供应商的快照时间无关。
    public let fetchedAt: Date
    public let response: Data

    public init(response: Data, fetchedAt: Date) throws(RatesError) {
        // 缓存按 UTF-8 字符串保存原始响应。
        guard String(data: response, encoding: .utf8) != nil,
            let rates = try? JSONDecoder().decode(ExchangeRates.self, from: response)
        else { throw .badResponse }
        guard !rates.rates.isEmpty, rates.rates.values.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw .badResponse
        }
        self.rates = rates
        self.fetchedAt = fetchedAt
        self.response = response
    }
}

/// 接口文档见 https://docs.openexchangerates.org/reference/latest-json
public enum OpenExchangeRates {
    private static let latestURL: URL = {
        guard let url = URL(string: "https://openexchangerates.org/api/latest.json") else {
            preconditionFailure("The latest.json URL literal is invalid.")
        }
        return url
    }()

    public static func latest(
        apiKey: String, session: URLSession, now: Date = Date()
    ) async throws(RatesError)
        -> RatesSnapshot
    {
        let url = latestURL.appending(queryItems: [URLQueryItem(name: "app_id", value: apiKey)])
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .network
        }
        guard let http = response as? HTTPURLResponse else { throw .badResponse }
        switch http.statusCode {
        case 200: return try RatesSnapshot(response: data, fetchedAt: now)
        case 401: throw .invalidKey
        case 403, 429: throw .quotaOrPlan
        default: throw .badResponse
        }
    }
}

public enum RatesCache {
    public static let fileName = "rates.json"

    private struct File: Codable {
        var fetchedAt: Date
        var response: String
    }

    /// 缓存缺失或无效时返回 nil。
    public static func load(from directory: URL) -> RatesSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: directory.appending(path: fileName)),
            let file = try? decoder.decode(File.self, from: data)
        else { return nil }
        return try? RatesSnapshot(response: Data(file.response.utf8), fetchedAt: file.fetchedAt)
    }

    public static func save(_ snapshot: RatesSnapshot, to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let file = File(fetchedAt: snapshot.fetchedAt, response: String(decoding: snapshot.response, as: UTF8.self))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(file).write(to: directory.appending(path: fileName), options: .atomic)
    }
}

public enum RatesSource: Sendable, Hashable {
    case builtIn
    case cached(fetchedAt: Date)
}

public struct RatesStatus: Sendable, Hashable {
    public static let refreshInterval: TimeInterval = 60 * 60

    public private(set) var snapshot: RatesSnapshot?
    public private(set) var lastError: RatesError?
    public private(set) var lastAttemptAt: Date?

    public init(snapshot: RatesSnapshot?) {
        self.snapshot = snapshot
    }

    public var source: RatesSource {
        snapshot.map { .cached(fetchedAt: $0.fetchedAt) } ?? .builtIn
    }

    /// 失败后也要等一个刷新周期，避免频繁重试耗尽额度。
    public func shouldRefresh(atLaunch: Bool, now: Date) -> Bool {
        if atLaunch { return true }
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
        apiKey: String, session: URLSession, now: Date = Date()
    ) async -> Result<RatesSnapshot, RatesError> {
        do throws(RatesError) {
            return .success(try await OpenExchangeRates.latest(apiKey: apiKey, session: session, now: now))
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
