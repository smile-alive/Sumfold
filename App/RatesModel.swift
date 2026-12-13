import Foundation
import Observation
import SumfoldEngine
import SumfoldLibrary

@Observable
final class RatesModel {
    // 每分钟只检查是否到期，实际刷新间隔由 RatesStatus 控制。
    private static let checkInterval = Duration.seconds(60)

    private(set) var rates = ExchangeRates.builtIn
    private(set) var status: RatesStatus
    private(set) var apiKey: String?
    private(set) var apiKeyError: String?
    private(set) var isRefreshing = false
    @ObservationIgnored var onChange: ((ExchangeRates) -> Void)?

    private let keyStore: APIKeyStore
    private let cacheDirectory: URL
    private var refreshTask: Task<Void, Never>?
    /// 更换 App ID 或发起新请求时，让旧响应失效，避免覆盖新缓存。
    private var generation = 0

    init(bundleID: String) {
        keyStore = APIKeyStore(service: bundleID)
        cacheDirectory = URL.cachesDirectory.appending(path: bundleID, directoryHint: .isDirectory)
        status = RatesStatus(snapshot: RatesCache.load(from: cacheDirectory))
        do {
            apiKey = try keyStore.read()
        } catch {
            apiKeyError = Self.message(for: error)
        }
        rates = currentRates
        startRefreshing()
    }

    var source: RatesSource {
        apiKey == nil ? .builtIn : status.source
    }

    func saveAPIKey(_ key: String) throws(KeychainError) {
        if key.isEmpty {
            try keyStore.delete()
        } else {
            try keyStore.save(key)
        }
        apiKey = key.isEmpty ? nil : key
        apiKeyError = nil
        generation += 1
        isRefreshing = false
        update()
        startRefreshing()
    }

    func refresh() async {
        guard let apiKey else { return }
        generation += 1
        let generation = generation
        isRefreshing = true
        let attemptedAt = Date()
        let result = await RatesStatus.fetch(apiKey: apiKey, session: .shared, now: attemptedAt)
        guard generation == self.generation else { return }
        isRefreshing = false
        status = status.committing(result, attemptedAt: attemptedAt, cacheDirectory: cacheDirectory)
        update()
    }

    static func message(for error: KeychainError) -> String {
        let detail = error.systemMessage ?? String(localized: "Unknown error")
        return String(localized: "Keychain error \(error.status): \(detail)")
    }

    private var currentRates: ExchangeRates {
        apiKey == nil ? .builtIn : status.snapshot?.rates ?? .builtIn
    }

    private func startRefreshing() {
        refreshTask?.cancel()
        guard apiKey != nil else { return }
        refreshTask = Task { [weak self] in
            var atLaunch = true
            while !Task.isCancelled {
                if let self, status.shouldRefresh(atLaunch: atLaunch, now: .now) {
                    await refresh()
                }
                atLaunch = false
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    private func update() {
        let rates = currentRates
        guard rates != self.rates else { return }
        self.rates = rates
        onChange?(rates)
    }
}
