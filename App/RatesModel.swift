import Foundation
import Observation
import SumfoldEngine
import SumfoldLibrary

/// 汇率：钥匙串里的 App ID、磁盘缓存、定时刷新，以及当前用来计算的汇率，见 docs/prd.md 5.7。
@Observable
final class RatesModel {
    // 只为下一次检查是否到期而醒来，真正的刷新间隔由 RatesStatus.shouldRefresh 决定。
    private static let checkInterval = Duration.seconds(60)

    private(set) var rates = ExchangeRates.builtIn
    private(set) var status: RatesStatus
    private(set) var apiKey: String?
    private(set) var apiKeyError: String?
    private(set) var isRefreshing = false
    /// 用来计算的汇率变了时调用。
    @ObservationIgnored var onChange: ((ExchangeRates) -> Void)?

    private let keyStore: APIKeyStore
    private let cacheDirectory: URL
    private var refreshTask: Task<Void, Never>?
    /// 每次发起刷新或换 key 加一。结果回来时它变了，说明结果已经过期，内存和缓存都不写。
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
        // 旧 key 还在途中的刷新结果作废。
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
        // 失败不提示，状态里留着原因给设置页。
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
