import SumfoldEngine
import SumfoldLibrary
import SwiftUI

extension View {
    /// iOS 脚注本身就是次要色，再叠一层会更浅；macOS 脚注默认是主色。
    func settingsFooterStyle() -> some View {
        #if os(macOS)
            foregroundStyle(.secondary)
        #else
            self
        #endif
    }
}

/// 两端设置共用的表单分组，外层的 Form 由各端提供。
struct CalculationSections: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.locale) private var locale

    var body: some View {
        @Bindable var model = model
        // 汇率表缺少当前币种时，Picker 仍需对应的选项。
        let all = Set(model.rates.rates.keys).union([model.currency])
        let common = Self.commonCurrencies.filter(all.contains)
        let others = all.subtracting(common).sorted()
        Section {
            Picker("Decimal Places", selection: $model.precision) {
                ForEach(LibraryModel.precisionRange, id: \.self) { places in
                    Text(places, format: .number).tag(places)
                }
            }
        } footer: {
            Text("Applies to plain numbers and percentages. Currencies use their standard decimal places.")
                .settingsFooterStyle()
        }
        Section {
            Picker("Conversion Currency", selection: $model.currency) {
                ForEach(common, id: \.self) { code in currencyItem(code) }
                Divider()
                ForEach(others, id: \.self) { code in currencyItem(code) }
            }
        } footer: {
            Text("Sorting by amount converts totals to this currency.")
                .settingsFooterStyle()
        }
    }

    /// 外汇交易量靠前的币种，加上中文用户常用的港币。
    static let commonCurrencies = ["CNY", "USD", "EUR", "GBP", "JPY", "HKD"]

    private func currencyItem(_ code: String) -> some View {
        Text(verbatim: locale.localizedString(forCurrencyCode: code).map { "\($0) (\(code))" } ?? code)
            .tag(code)
    }
}

struct RatesSections: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        RatesSection(model: library.ratesModel.fiat, title: "Fiat Currencies")
        RatesSection(model: library.ratesModel.crypto, title: "Cryptocurrencies")
    }
}

private struct RatesSection: View {
    let model: RatesFeed
    let title: LocalizedStringKey
    @State private var apiKey = ""
    @State private var saveError: String?

    private var key: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let update = lastUpdate
        Section {
            credentials
            #if os(macOS)
                LabeledContent(update.label) {
                    HStack {
                        update.value
                        progress
                        refreshButton.fixedSize()
                    }
                }
            #else
                LabeledContent(update.label) { update.value }
                HStack {
                    refreshButton
                    Spacer()
                    progress
                }
            #endif
        } header: {
            Text(title)
        } footer: {
            if let error = saveError ?? model.apiKeyError.map(Self.message(for:)) {
                Text(error).settingsFooterStyle()
            }
            if model.apiKey != nil, let error = model.status.lastError {
                Text(Self.message(for: error)).settingsFooterStyle()
            }
            if !model.hasUsableAPIKey, model.apiKeyError == nil, let url = URL(string: signUpURL) {
                Link(destination: url) {
                    Text("Get a free API Key")
                        #if os(iOS)
                            .frame(minHeight: 44)
                        #endif
                }
            }
        }
    }

    @ViewBuilder private var credentials: some View {
        let keyLabel: LocalizedStringKey = "API Key"
        let field = SecureField(keyLabel, text: $apiKey, prompt: Text("Paste your API Key"))
            .labelsHidden()
            .onSubmit(save)
            .onAppear { apiKey = model.apiKey ?? "" }
        let saveButton = Button("Save", action: save)
            .disabled(key == (model.apiKey ?? ""))
        #if os(iOS)
            // iOS 的 LabeledContent 放不下长输入框时会换到标签下一行。
            HStack(spacing: 16) {
                Text(keyLabel)
                field
                    .fixedSize()
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                    .clipped()
                saveButton.buttonStyle(.bordered)
            }
        #else
            LabeledContent(keyLabel) {
                HStack {
                    field
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.primary)
                    saveButton
                }
            }
        #endif
    }

    private var signUpURL: String {
        switch model.provider {
        case .openExchangeRates: "https://openexchangerates.org/signup/free"
        case .coinMarketCap: "https://coinmarketcap.com/api/pricing/"
        }
    }

    private var lastUpdate: (label: LocalizedStringKey, value: Text) {
        if let snapshot = model.snapshot {
            return ("Last Updated", Text(snapshot.fetchedAt, format: .dateTime.year().month().day().hour().minute()))
        }
        if model.provider == .openExchangeRates {
            return ("Built-in rates", Text(ExchangeRates.builtIn.timestamp, format: .dateTime.year().month().day()))
        }
        return ("Last Updated", Text(verbatim: "-"))
    }

    private var refreshButton: some View {
        Button("Refresh Now", action: model.refresh)
            .disabled(!model.hasUsableAPIKey || model.isRefreshing)
    }

    private var progress: some View {
        // 保留进度条的位置，避免刷新时按钮移动。
        ProgressView()
            .controlSize(.small)
            .opacity(model.isRefreshing ? 1 : 0)
            .accessibilityHidden(!model.isRefreshing)
    }

    private func save() {
        guard key != (model.apiKey ?? "") else { return }
        do {
            try model.saveAPIKey(key)
            saveError = nil
        } catch {
            saveError = Self.message(for: error)
        }
    }

    private static func message(for error: KeychainError) -> String {
        let detail = error.systemMessage ?? String(appLocalized: "Unknown error")
        return String(appLocalized: "Keychain error \(error.status): \(detail)")
    }

    private static func message(for error: RatesError) -> String {
        switch error {
        case .invalidKey: String(appLocalized: "Update failed. The API Key isn't valid.")
        case .quotaOrPlan: String(appLocalized: "Update failed. Check your plan or monthly quota.")
        case .network: String(appLocalized: "Update failed. Couldn't reach the provider.")
        case .badResponse: String(appLocalized: "Update failed. The provider returned invalid data.")
        case .cacheNotSaved: String(appLocalized: "Rates updated, but couldn't be saved locally.")
        }
    }
}
