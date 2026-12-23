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
    case general, calculation, appearance, shortcuts, rates
}

struct SettingsView: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            Tab(value: .general) {
                GeneralSettings()
            } label: {
                SettingsTabLabel(title: "General", icon: .general)
            }
            Tab(value: .calculation) {
                CalculationSettings()
            } label: {
                SettingsTabLabel(title: "Calculation", icon: .calculation)
            }
            Tab(value: .appearance) {
                AppearanceSettings()
            } label: {
                SettingsTabLabel(title: "Appearance", icon: .appearance)
            }
            Tab(value: .shortcuts) {
                ShortcutsSettings()
            } label: {
                SettingsTabLabel(title: "Shortcuts", icon: .shortcuts)
            }
            Tab(value: SettingsTab.rates) {
                RatesFormLayout { RatesSettings() }
            } label: {
                SettingsTabLabel(title: "Exchange Rates", icon: .rates)
            }
        }
        .frame(width: 480)
    }
}

/// 图标要一直用同一个 NSImage。用 systemImage 时，SwiftUI 每次切换标签都会新建图片，
/// 主屏是 2x、窗口在 1x 外接屏上时图标会抖动 1px（FB26073397）。
private struct SettingsTabLabel: View {
    let title: LocalizedStringKey
    let icon: NSImage

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(nsImage: icon)
        }
    }
}

extension NSImage {
    fileprivate static let general = settingsIcon("gearshape")
    fileprivate static let calculation = settingsIcon("function")
    fileprivate static let appearance = settingsIcon("circle.lefthalf.filled")
    fileprivate static let shortcuts = settingsIcon("command")
    fileprivate static let rates = settingsIcon("dollarsign.arrow.circlepath")

    private static func settingsIcon(_ symbolName: String) -> NSImage {
        guard let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else {
            preconditionFailure("Missing SF Symbol \(symbolName).")
        }
        return image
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

private struct CenteredLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            configuration.content.foregroundStyle(.secondary)
        }
    }
}

private struct GeneralSettings: View {
    @Environment(LibraryModel.self) private var model
    @State private var loginItem = LoginItem()
    @Environment(\.appearsActive) private var appearsActive
    @State private var isChoosingRoot = false
    @State private var chooseError: String?
    @AppStorage(AppDelegate.showsStatusItemKey) private var showsStatusItem = AppDelegate.showsStatusItemDefault
    @AppStorage(ShortcutStore.autoFormatKey) private var formatsAutomatically = false

    var body: some View {
        SettingsForm {
            Section {
                Toggle("Open at Login", isOn: $loginItem.isOn)
                LanguagePicker()
                Toggle("Show in Menu Bar", isOn: $showsStatusItem)
            } footer: {
                if let error = loginItem.errorMessage {
                    Text(error).foregroundStyle(.secondary)
                }
                if AppLanguage.shared.needsMenuRestart {
                    Text("Restart Sumfold to update system menus.").foregroundStyle(.secondary)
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
                .labeledContentStyle(CenteredLabeledContentStyle())
            } footer: {
                if let chooseError {
                    Text(chooseError).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Format Automatically", isOn: $formatsAutomatically)
            } header: {
                Text("Format Bill")
            }
        }
        // 主窗口关闭后，设置窗口仍需独立选取目录并显示错误。
        .fileImporter(isPresented: $isChoosingRoot, allowedContentTypes: [.folder]) { result in
            Task {
                do {
                    try await model.chooseRoot(try result.get())
                    chooseError = nil
                } catch {
                    chooseError = LibraryModel.message(for: error)
                }
            }
        }
        // 用户可能在系统设置里更改了登录项，切回设置窗口时重新读取。
        .onChange(of: appearsActive, initial: true) { _, isActive in
            if isActive { loginItem.refresh() }
        }
    }
}

private struct CalculationSettings: View {
    var body: some View {
        SettingsForm { CalculationSections() }
    }
}

private struct AppearanceSettings: View {
    @AppStorage(Theme.storageKey) private var theme = Theme.defaultValue
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultPoints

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
                LabeledContent("Editor Font Size") {
                    HStack(spacing: 8) {
                        Text(verbatim: "\(fontSize) pt")
                            .monospacedDigit()
                        Stepper(
                            "Editor Font Size", value: $fontSize, in: EditorFontSize.range, step: EditorFontSize.step
                        )
                        .labelsHidden()
                    }
                }
                .labeledContentStyle(CenteredLabeledContentStyle())
            }
        }
        .onChange(of: theme) { NSApp.appearance = theme.appearance }
    }
}

private struct ShortcutsSettings: View {
    private var store = ShortcutStore.shared

    var body: some View {
        SettingsForm {
            Section("Editing") {
                recorder(for: .formatBill)
                recorder(for: .toggleComment)
                recorder(for: .toggleHeader)
                recorder(for: .insertSum)
            }
            Section("Copy") {
                recorder(for: .copyLineResult)
                recorder(for: .copyTotal)
            }
            Section("Global") {
                KeyboardShortcuts.Recorder("Show or Hide Sumfold", name: .toggleApp) { _ in
                    store.refreshGlobalShortcut()
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Reset to Defaults") { store.resetAll() }
                        .disabled(!store.hasCustomShortcuts)
                }
            }
        }
        .labeledContentStyle(CenteredLabeledContentStyle())
    }

    private func recorder(for action: AppShortcut) -> some View {
        KeyboardShortcuts.Recorder(
            action.title,
            shortcut: Binding(
                get: { store.shortcut(for: action) },
                set: { store.set($0, for: action) })
        )
        // 菜单项只接受 SwiftUI 能表示的按键，小键盘等按键存下来也不会生效。
        .shortcutValidation { shortcut in
            if shortcut.toSwiftUI == nil {
                return .disallow(reason: String(appLocalized: "This key can't be used for menu shortcuts."))
            }
            if let existing = store.conflict(for: shortcut, excluding: action) {
                return .disallow(reason: String(appLocalized: "Already used by \"\(existing.title)\"."))
            }
            return .allow
        }
        // 参考 JetBrains 和 Xcode：冲突时说明被谁占用，由用户决定是否仍然使用。
        // 主菜单含系统「服务」项，默认的拦截会挡掉很多可用组合。
        .keyboardShortcutsConflictPolicy(KeyboardShortcuts.ConflictPolicy(menuItem: .warn))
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
    var body: some View {
        SettingsForm { RatesSections() }
            .labeledContentStyle(CenteredLabeledContentStyle())
    }
}
