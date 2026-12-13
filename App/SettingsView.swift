import AppKit
import KeyboardShortcuts
import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UniformTypeIdentifiers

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

// 编辑器横幅需要跨窗口选中汇率页。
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
                RatesFormLayout { RatesSettings() }
            }
        }
        .frame(width: 460)
    }
}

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
    @AppStorage(FormatSettings.autoFormatKey) private var formatsAutomatically = false
    @AppStorage(FormatSettings.shortcutKey) private var formatShortcut: String?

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
                                .frame(maxWidth: 200, alignment: .trailing)
                                .help(root.path)
                        } else {
                            Text("Not Chosen")
                        }
                        Button("Change…") { isChoosingRoot = true }
                            .fixedSize()
                    }
                }
            } footer: {
                if let chooseError {
                    Text(chooseError).foregroundStyle(.secondary)
                }
            }
            Section {
                KeyboardShortcuts.Recorder(
                    "Shortcut",
                    shortcut: Binding(
                        get: { FormatSettings.shortcut(from: formatShortcut) },
                        set: { formatShortcut = FormatSettings.stored($0) })
                )
                // 菜单项只接受 SwiftUI 能表示的按键，小键盘等按键存下来也不会生效。
                .shortcutValidation { shortcut in
                    shortcut.toSwiftUI == nil
                        ? .disallow(reason: String(localized: "This key can't be used for menu shortcuts."))
                        : .allow
                }
                // 参考 JetBrains 和 Xcode：冲突时说明被谁占用，由用户决定是否仍然使用。
                // 主菜单含系统「服务」项，默认的拦截会挡掉很多可用组合。
                .keyboardShortcutsConflictPolicy(KeyboardShortcuts.ConflictPolicy(menuItem: .warn))
                Toggle("Format Automatically", isOn: $formatsAutomatically)
            } header: {
                Text("Format Bill")
            }
        }
        // 主窗口关闭后，设置窗口仍需独立选取目录并显示错误。
        .fileImporter(isPresented: $isChoosingRoot, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): chooseError = model.chooseRoot(url)
            case .failure(let error): chooseError = error.localizedDescription
            }
        }
        // 用户可能在系统设置里更改了登录项。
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
        // 汇率表缺少当前币种时，Picker 仍需对应的选项。
        let all = Set(model.rates.rates.keys).union([model.currency])
        let common = Self.commonCurrencies.filter(all.contains)
        let others = all.subtracting(common).sorted()
        SettingsForm {
            Section {
                Picker("Decimal Places", selection: $model.precision) {
                    ForEach(LibraryModel.precisionRange, id: \.self) { places in
                        Text(places, format: .number).tag(places)
                    }
                }
            } footer: {
                Text("Applies to plain numbers and percentages. Currencies use their standard decimal places.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Display Currency", selection: $model.currency) {
                    ForEach(common, id: \.self) { code in Self.currencyItem(code) }
                    Divider()
                    ForEach(others, id: \.self) { code in Self.currencyItem(code) }
                }
            } footer: {
                Text("Sorting by amount converts totals to this currency.")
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

    private static func points(_ size: EditorFontSize) -> Int {
        Int(size.pointSize(forWidth: 0))
    }
}

/// 表单高度带 0.5 pt 时，刷新按钮重新启用会让整页下移 1 pt。
private struct RatesFormLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height.rounded(.up))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

private struct RatesSettings: View {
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
        SettingsForm {
            Section {
                LabeledContent("App ID") {
                    HStack {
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
                LabeledContent {
                    Button("Refresh Now") { Task { await model.refresh() } }
                        .disabled(model.apiKey == nil || model.isRefreshing)
                } label: {
                    // 保留进度条的位置，避免刷新时按钮移动。
                    ProgressView()
                        .controlSize(.small)
                        .opacity(model.isRefreshing ? 1 : 0)
                        .accessibilityHidden(!model.isRefreshing)
                }
            } footer: {
                if model.apiKey != nil, let error = model.status.lastError {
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
            saveError = RatesModel.message(for: error)
        }
    }

    private static func message(for error: RatesError) -> String {
        switch error {
        case .invalidKey: String(localized: "The last update failed. The App ID isn't valid.")
        case .quotaOrPlan:
            String(
                localized:
                    "The last update failed. Your Open Exchange Rates plan doesn't allow it, or this month's quota is used up."
            )
        case .network: String(localized: "The last update failed. Open Exchange Rates couldn't be reached.")
        case .badResponse:
            String(localized: "The last update failed. Open Exchange Rates sent a response that couldn't be read.")
        case .cacheNotSaved:
            String(
                localized: "The rates were updated but couldn't be saved, so the next launch starts with older rates.")
        }
    }
}
