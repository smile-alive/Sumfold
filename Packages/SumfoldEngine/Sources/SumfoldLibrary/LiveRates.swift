import Foundation
import SumfoldEngine

/// 设置页能展示的汇率刷新失败原因（docs/prd.md 6）。不带关联值：`URLError` 里的 URL 含有 App ID。
public enum RatesError: Error, Sendable, Hashable {
    /// 401：key 缺失或无效。
    case invalidKey
    /// 403 或 429：套餐不支持该接口、额度用完或因超量被限制。
    case quotaOrPlan
    case network
    /// 其他状态码，或响应体解不出汇率。
    case badResponse
    /// 汇率已取到并在内存里生效，但写不进缓存目录，下次启动会用旧缓存。
    case cacheNotSaved
}

/// 一次成功取到的汇率，连同供应商的原始 JSON，缓存时原样写盘。
public struct RatesSnapshot: Sendable, Hashable {
    public let rates: ExchangeRates
    /// 本机取到的时间，不是供应商 JSON 里的 `timestamp`，刷新间隔按它算。
    public let fetchedAt: Date
    public let response: Data

    public init(response: Data, fetchedAt: Date) throws(RatesError) {
        // 缓存把原始 JSON 存成字符串，所以先要求它是 UTF-8。
        guard String(data: response, encoding: .utf8) != nil,
            let rates = try? JSONDecoder().decode(ExchangeRates.self, from: response)
        else { throw .badResponse }
        // 空表或零、负数的汇率一旦生效并写进缓存，所有换算都会错，不如留着旧汇率。
        guard !rates.rates.isEmpty, rates.rates.values.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw .badResponse
        }
        self.rates = rates
        self.fetchedAt = fetchedAt
        self.response = response
    }
}

/// Open Exchange Rates 的 `latest.json`（https://docs.openexchangerates.org/reference/latest-json ）。
public enum OpenExchangeRates {
    private static let latestURL: URL = {
        guard let url = URL(string: "https://openexchangerates.org/api/latest.json") else {
            preconditionFailure("the latest.json URL literal is invalid")
        }
        return url
    }()

    /// - Parameter session: 测试传入只装了 stub `URLProtocol` 的 session。
    public static func latest(
        apiKey: String, session: URLSession, now: Date = Date()
    ) async throws(RatesError)
        -> RatesSnapshot
    {
        let url = latestURL.appending(queryItems: [URLQueryItem(name: "app_id", value: apiKey)])
        // 刷新本身就是要新数据，不能拿到 URLCache 里的旧响应。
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

/// `<缓存目录>/rates.json`：供应商原始 JSON 加取到的时间。
public enum RatesCache {
    public static let fileName = "rates.json"

    private struct File: Codable {
        var fetchedAt: Date
        var response: String
    }

    /// 文件缺失、损坏或解不出汇率时返回 nil，调用方回到内置汇率。
    public static func load(from directory: URL) -> RatesSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: directory.appending(path: fileName)),
            let file = try? decoder.decode(File.self, from: data)
        else { return nil }
        return try? RatesSnapshot(response: Data(file.response.utf8), fetchedAt: file.fetchedAt)
    }

    /// 目录不存在时创建；原子写入，崩溃不会留下半个文件。
    public static func save(_ snapshot: RatesSnapshot, to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let file = File(fetchedAt: snapshot.fetchedAt, response: String(decoding: snapshot.response, as: UTF8.self))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(file).write(to: directory.appending(path: fileName), options: .atomic)
    }
}

public enum RatesSource: Sendable, Hashable {
    /// 随 app 打包的离线汇率。
    case builtIn
    case cached(fetchedAt: Date)
}

/// 设置页和编辑区横幅要的汇率状态。值类型，由 app 的界面模型持有并在每次刷新后整体替换。
public struct RatesStatus: Sendable, Hashable {
    public static let refreshInterval: TimeInterval = 60 * 60

    /// nil 时用内置汇率。
    public private(set) var snapshot: RatesSnapshot?
    /// 最近一次刷新的失败原因，刷新成功后清空。
    public private(set) var lastError: RatesError?
    /// 最近一次发起刷新的时间，不论成败。
    public private(set) var lastAttemptAt: Date?

    /// - Parameter snapshot: 启动时传 `RatesCache.load(from:)` 的结果。
    public init(snapshot: RatesSnapshot?) {
        self.snapshot = snapshot
    }

    public var source: RatesSource {
        snapshot.map { .cached(fetchedAt: $0.fetchedAt) } ?? .builtIn
    }

    /// 启动时刷新一次，之后汇率超过一小时就刷新（docs/prd.md 5.7）。同时看上次尝试的时间，失败后也隔一小时才重试，
    /// 不会每次检查都打一次接口、耗尽免费额度。
    public func shouldRefresh(atLaunch: Bool, now: Date) -> Bool {
        if atLaunch { return true }
        guard let latest = [snapshot?.fetchedAt, lastAttemptAt].compactMap({ $0 }).max() else { return true }
        return now.timeIntervalSince(latest) >= Self.refreshInterval
    }

    /// 记下一次刷新的结果：成功换上新汇率，失败保留原来的汇率，只更新错误。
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

    /// 取最新汇率、写缓存，返回新状态。
    public func refreshed(
        apiKey: String, session: URLSession, cacheDirectory: URL, now: Date = Date()
    ) async
        -> RatesStatus
    {
        let result: Result<RatesSnapshot, RatesError>
        do throws(RatesError) {
            let snapshot = try await OpenExchangeRates.latest(apiKey: apiKey, session: session, now: now)
            result = .success(snapshot)
        } catch {
            result = .failure(error)
        }
        var status = applying(result, attemptedAt: now)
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
