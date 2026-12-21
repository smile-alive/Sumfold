import Foundation
import Observation
import SumfoldEngine
import SumfoldLibrary

@Observable
final class RatesModel {
    let fiat: RatesFeed
    let crypto: RatesFeed
    private(set) var rates: ExchangeRates
    @ObservationIgnored var onChange: ((ExchangeRates) -> Void)?

    init(bundleID: String) {
        let directory = URL.cachesDirectory.appending(path: bundleID, directoryHint: .isDirectory)
        let session = URLSession(configuration: .ephemeral)
        fiat = RatesFeed(provider: .openExchangeRates, service: bundleID, cacheDirectory: directory, session: session)
        crypto = RatesFeed(provider: .coinMarketCap, service: bundleID, cacheDirectory: directory, session: session)
        rates = .combined(fiat: fiat.snapshot, crypto: crypto.snapshot)
        fiat.onChange = { [weak self] in self?.update() }
        crypto.onChange = { [weak self] in self?.update() }
    }

    func refreshIfNeeded() {
        fiat.refreshIfNeeded()
        crypto.refreshIfNeeded()
    }

    private func update() {
        let rates = ExchangeRates.combined(fiat: fiat.snapshot, crypto: crypto.snapshot)
        guard rates != self.rates else { return }
        self.rates = rates
        onChange?(rates)
    }
}
