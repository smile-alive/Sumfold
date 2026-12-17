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

    private static let commonCurrencies = ["CNY", "USD", "EUR", "GBP", "JPY", "HKD"]

    private func currencyItem(_ code: String) -> some View {
        Text(verbatim: locale.localizedString(forCurrencyCode: code).map { "\($0) (\(code))" } ?? code)
            .tag(code)
    }
}

struct RatesSections: View {
    private static let signUpURL: URL = {
        guard let url = URL(string: "https://openexchangerates.org/signup/free") else {
            preconditionFailure("the sign-up URL literal does not parse")
        }
        return url
    }()

    @Environment(LibraryModel.self) private var library
    @State private var apiKey = ""
    @State private var saveError: String?

    private var model: RatesModel { library.ratesModel }

    var body: some View {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let field = SecureField("App ID", text: $apiKey, prompt: Text("Paste your App ID"))
            .labelsHidden()
            .onSubmit(save)
            .onAppear { apiKey = model.apiKey ?? "" }
        let saveButton = Button("Save", action: save)
            .disabled(key == (model.apiKey ?? ""))
        Section {
            #if os(iOS)
                // iOS 的 LabeledContent 放不下长输入框时会换到标签下一行，这里固定成一行。
                HStack(spacing: 16) {
                    Text("App ID")
                    // 按全文宽度排版再裁剪，失焦时圆点不会截成省略号。
                    field
                        .fixedSize()
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                        .clipped()
                    saveButton.buttonStyle(.bordered)
                }
            #else
                LabeledContent("App ID") {
                    HStack {
                        field
                        saveButton
                    }
                }
            #endif
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let error = saveError ?? model.apiKeyError {
                    Text(error)
                        .settingsFooterStyle()
                }
                Link("Get a free App ID from Open Exchange Rates", destination: Self.signUpURL)
            }
            .multilineTextAlignment(.leading)
        }
        Section {
            switch model.source {
            case .builtIn:
                LabeledContent("Source", value: String(localized: "Built-in rates"))
                LabeledContent("Date") {
                    Text(ExchangeRates.builtIn.timestamp, format: .dateTime.year().month().day())
                }
            case .cached(let fetchedAt):
                LabeledContent("Source") { Text(verbatim: "Open Exchange Rates") }
                LabeledContent("Last Updated") {
                    Text(fetchedAt, format: .dateTime.year().month().day().hour().minute())
                }
            }
            // 保留进度条的位置，避免刷新时按钮移动。
            let progress = ProgressView()
                .controlSize(.small)
                .opacity(model.isRefreshing ? 1 : 0)
                .accessibilityHidden(!model.isRefreshing)
            #if os(iOS)
                // 整行做成按钮，点按区域不只是文字。
                Button {
                    Task { await model.refresh() }
                } label: {
                    HStack {
                        Text("Refresh Now")
                        Spacer()
                        progress
                    }
                }
                .disabled(model.apiKey == nil || model.isRefreshing)
            #else
                LabeledContent {
                    Button("Refresh Now") { Task { await model.refresh() } }
                        .disabled(model.apiKey == nil || model.isRefreshing)
                } label: {
                    progress
                }
            #endif
        } footer: {
            if model.apiKey != nil, let error = model.status.lastError {
                Text(Self.message(for: error))
                    .settingsFooterStyle()
            }
        }
    }

    private func save() {
        do {
            try model.saveAPIKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
            saveError = nil
        } catch {
            saveError = RatesModel.message(for: error)
        }
    }

    private static func message(for error: RatesError) -> String {
        switch error {
        case .invalidKey: String(localized: "Update failed. The App ID isn't valid.")
        case .quotaOrPlan:
            String(localized: "Update failed. Check your Open Exchange Rates plan or monthly quota.")
        case .network: String(localized: "Update failed. Couldn't reach Open Exchange Rates.")
        case .badResponse: String(localized: "Update failed. Open Exchange Rates returned invalid data.")
        case .cacheNotSaved: String(localized: "Rates updated, but couldn't be saved locally.")
        }
    }
}
