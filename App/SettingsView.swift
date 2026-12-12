import AppKit
import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UniformTypeIdentifiers

/// 浅色、深色或跟随系统（docs/prd.md 3.2）。作用于整个应用，设置窗口也跟着变。
enum Theme: String, CaseIterable {
    case system, light, dark

    static let storageKey = "Theme"
    static let defaultValue = Theme.system

    static var saved: Theme {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Theme.init(rawValue:)) ?? defaultValue
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

// 由资料库模型持有，编辑区横幅可以直接把设置窗口切到汇率页。
enum SettingsTab: Hashable {
    case general, calculation, appearance, rates
}

struct SettingsView: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            Tab("General", systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab("Calculation", systemImage: "function", value: .calculation) { CalculationSettings() }
            Tab("Appearance", systemImage: "circle.lefthalf.filled", value: .appearance) { AppearanceSettings() }
            Tab("Exchange Rates", systemImage: "dollarsign.arrow.circlepath", value: SettingsTab.rates) {
                RatesSettings()
            }
        }
        .frame(width: 460)
    }
}

/// 高度随内容的分组 Form。它的理想高度略小于内容，会冒出滚动条，所以窗口取到这个高度后关掉滚动。
/// 内容仍比可见区域高约 1 pt，滚动位置一重排就在顶端和底端之间跳，整页上下抖一下（点「立即更新」时录屏可见），
/// 所以固定贴着顶端。
private struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .defaultScrollAnchor(.top)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @Environment(LibraryModel.self) private var model
    @State private var loginItem = LoginItem()
    @State private var isChoosingRoot = false
    @State private var chooseError: String?
    @AppStorage(AppDelegate.showsStatusItemKey) private var showsStatusItem = AppDelegate.showsStatusItemDefault

    var body: some View {
        SettingsForm {
            Section {
                Toggle(
                    "Open at Login",
                    isOn: Binding(get: { loginItem.isEnabled }, set: { loginItem.setEnabled($0) }))
                Toggle("Show in Menu Bar", isOn: $showsStatusItem)
            } footer: {
                if let error = loginItem.errorMessage {
                    Text(error).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("Library Location") {
                    HStack {
                        if let root = model.root {
                            Text(verbatim: (root.path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(root.path)
                        } else {
                            Text("Not Chosen")
                        }
                        Button("Change…") { isChoosingRoot = true }
                    }
                }
            } footer: {
                if let chooseError {
                    Text(chooseError).foregroundStyle(.secondary)
                }
            }
        }
        // 主窗口关着时它的 fileImporter 不在，设置窗口要有自己的；错误也留在这里显示，主窗口的弹窗这时看不到。
        .fileImporter(isPresented: $isChoosingRoot, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): chooseError = model.chooseRoot(url)
            case .failure(let error): chooseError = error.localizedDescription
            }
        }
        // 用户可能去系统设置里批准或关掉了登录项，回到这里时重读一次。
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
    }
}

private struct CalculationSettings: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // 当前选择不在汇率里时也列出来，否则 Picker 没有对应的项。
        let all = Set(model.rates.rates.keys).union([model.currency])
        // 全部币种有一百多项，常用的放在最上面，不用在长菜单里翻找。
        let common = Self.commonCurrencies.filter(all.contains)
        let others = all.subtracting(common).sorted()
        SettingsForm {
            Section {
                LabeledContent("Decimal Places") {
                    Stepper(value: $model.precision, in: LibraryModel.precisionRange) {
                        Text(model.precision, format: .number)
                            .monospacedDigit()
                    }
                }
            } footer: {
                Text("Applies to plain numbers and percentages. Currencies use their standard decimal places.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Currency Symbol Position", selection: $model.symbolPosition) {
                    Text("Before Amount").tag(CurrencySymbolPosition.before)
                    Text("After Amount").tag(CurrencySymbolPosition.after)
                }
            }
            Section {
                Picker("Display Currency", selection: $model.currency) {
                    ForEach(common, id: \.self) { code in Self.currencyItem(code) }
                    Divider()
                    ForEach(others, id: \.self) { code in Self.currencyItem(code) }
                }
            } footer: {
                Text("Folder totals are shown in this currency.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static let commonCurrencies = ["CNY", "USD", "EUR", "GBP", "JPY", "HKD"]

    private static func currencyItem(_ code: String) -> some View {
        Text(verbatim: Locale.current.localizedString(forCurrencyCode: code).map { "\($0) (\(code))" } ?? code)
            .tag(code)
    }
}

private struct AppearanceSettings: View {
    @AppStorage(Theme.storageKey) private var theme = Theme.defaultValue
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultValue

    var body: some View {
        SettingsForm {
            Section {
                Picker("Theme", selection: $theme) {
                    Text("System").tag(Theme.system)
                    Text("Light").tag(Theme.light)
                    Text("Dark").tag(Theme.dark)
                }
                .pickerStyle(.inline)
            }
            Section {
                Picker("Editor Font Size", selection: $fontSize) {
                    Text("Small (\(Self.points(.small)) pt)").tag(EditorFontSize.small)
                    Text("Medium (\(Self.points(.medium)) pt)").tag(EditorFontSize.medium)
                    Text("Large (\(Self.points(.large)) pt)").tag(EditorFontSize.large)
                    Text("Dynamic").tag(EditorFontSize.dynamic)
                }
            } footer: {
                if fontSize == .dynamic {
                    Text("Dynamic follows the width of the editor.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: theme) { NSApp.appearance = theme.appearance }
    }

    /// 固定档位的字号和编辑区宽度无关，数值只在 `EditorFontSize` 里写一次。
    private static func points(_ size: EditorFontSize) -> Int {
        Int(size.pointSize(forWidth: 0))
    }
}

private struct RatesSettings: View {
    private static let signUpURL: URL = {
        guard let url = URL(string: "https://openexchangerates.org/signup/free") else {
            preconditionFailure("the sign-up URL literal does not parse")
        }
        return url
    }()

    @Environment(LibraryModel.self) private var model
    @State private var apiKey = ""
    @State private var saveError: String?

    var body: some View {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        SettingsForm {
            Section {
                LabeledContent("App ID") {
                    HStack {
                        // 只在提交时保存：每敲一个字符就存一次会拿半截 key 去请求接口。
                        SecureField("App ID", text: $apiKey, prompt: Text("Paste your App ID"))
                            .labelsHidden()
                            .onSubmit(save)
                        Button("Save", action: save)
                            .disabled(key == (model.apiKey ?? ""))
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let error = saveError ?? model.apiKeyError {
                        Text(error)
                            .foregroundStyle(.secondary)
                    }
                    Link("Get a free App ID from Open Exchange Rates", destination: Self.signUpURL)
                }
            }
            Section {
                switch model.ratesSource {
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
                LabeledContent {
                    Button("Refresh Now") { Task { await model.refreshRates() } }
                        .disabled(model.apiKey == nil || model.isRefreshingRates)
                } label: {
                    // 一直占位、只切换透明度，刷新开始和结束时这一行的高度和按钮位置都不变。
                    ProgressView()
                        .controlSize(.small)
                        .opacity(model.isRefreshingRates ? 1 : 0)
                        .accessibilityHidden(!model.isRefreshingRates)
                }
            } footer: {
                if model.apiKey != nil, let error = model.ratesStatus.lastError {
                    Text(Self.message(for: error))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { apiKey = model.apiKey ?? "" }
    }

    private func save() {
        do {
            try model.saveAPIKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
            saveError = nil
        } catch {
            saveError = LibraryModel.message(for: error)
        }
    }

    private static func message(for error: RatesError) -> String {
        switch error {
        case .invalidKey: String(localized: "The last update failed: the App ID isn't valid.")
        case .quotaOrPlan:
            String(
                localized:
                    "The last update failed: your Open Exchange Rates plan doesn't allow it, or this month's quota is used up."
            )
        case .network: String(localized: "The last update failed: Open Exchange Rates couldn't be reached.")
        case .badResponse:
            String(localized: "The last update failed: Open Exchange Rates sent a response that couldn't be read.")
        case .cacheNotSaved:
            String(
                localized: "The rates were updated but couldn't be saved, so the next launch starts with older rates.")
        }
    }
}
