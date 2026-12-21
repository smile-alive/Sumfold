import Foundation
import Observation
import SumfoldEngine

@MainActor
@Observable
public final class RatesFeed {
    public let provider: RatesProvider
    public private(set) var apiKey: String?
    public private(set) var apiKeyError: KeychainError?
    public private(set) var status: RatesStatus
    public var hasUsableAPIKey: Bool { apiKey != nil && status.lastError != .invalidKey }
    public var snapshot: RatesSnapshot? { apiKey == nil ? nil : status.snapshot }
    public var isRefreshing: Bool { refreshTask != nil }
    @ObservationIgnored public var onChange: (() -> Void)?

    private let keyStore: APIKeyStore
    private let cacheDirectory: URL
    private let session: URLSession
    package private(set) var refreshTask: Task<Void, Never>?

    public init(provider: RatesProvider, service: String, cacheDirectory: URL, session: URLSession) {
        self.provider = provider
        self.cacheDirectory = cacheDirectory
        self.session = session
        keyStore = APIKeyStore(service: service, provider: provider)
        status = RatesStatus(snapshot: RatesCache.load(for: provider, from: cacheDirectory))
        do {
            apiKey = try keyStore.read()
        } catch {
            apiKeyError = error
        }
    }

    public func saveAPIKey(_ key: String) throws(KeychainError) {
        if key.isEmpty {
            try keyStore.delete()
            RatesCache.clear(for: provider, from: cacheDirectory)
        } else {
            try keyStore.save(key)
        }
        apiKey = key.isEmpty ? nil : key
        apiKeyError = nil
        refreshTask?.cancel()
        refreshTask = nil
        status = RatesStatus(snapshot: key.isEmpty ? nil : status.snapshot)
        onChange?()
        refresh()
    }

    public func refreshIfNeeded() {
        guard status.shouldRefresh(now: .now) else { return }
        refresh()
    }

    public func refresh() {
        guard let apiKey, refreshTask == nil else { return }
        refreshTask = Task { [weak self, provider, session] in
            guard !Task.isCancelled else { return }
            let attemptedAt = Date.now
            let result = await RatesStatus.fetch(
                provider: provider, apiKey: apiKey, session: session, now: attemptedAt)
            // 更换或清空密钥后，旧请求仍可能返回，不能让它覆盖缓存或清空新任务。
            guard !Task.isCancelled, let self else { return }
            status = status.committing(result, attemptedAt: attemptedAt, cacheDirectory: cacheDirectory)
            refreshTask = nil
            onChange?()
        }
    }
}
