import Foundation
import Observation

@Observable
final class AppLanguage {
    enum Choice: String {
        case system
        case english = "en"
        case simplifiedChinese = "zh-Hans"
        case traditionalChinese = "zh-Hant"

        var locale: Locale {
            guard self != .system else { return .autoupdatingCurrent }
            // 只改语言和文字体系，保留用户的地区、日历和时间格式。
            var components = Locale.Components(locale: .current)
            let language = Locale.Language.Components(identifier: rawValue)
            components.languageComponents.languageCode = language.languageCode
            components.languageComponents.script = language.script
            return Locale(components: components)
        }
    }

    static let shared = AppLanguage()
    private static let key = "AppLanguage"
    private let defaults: UserDefaults
    private(set) var locale: Locale
    #if os(macOS)
        private static let menuLanguagesKey = "AppleLanguages"
        private let menuLanguage = Bundle.main.preferredLocalizations.first

        var needsMenuRestart: Bool {
            menuLanguage != Self.preferredLanguage(in: [locale.identifier])
        }

        private static func preferredLanguage(in languages: [String]?) -> String? {
            Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: languages).first
        }
    #endif

    var selection: Choice {
        didSet {
            guard selection != oldValue else { return }
            if selection == .system {
                defaults.removeObject(forKey: Self.key)
                #if os(macOS)
                    // 进程的 Locale.current 仍可能是启动时的语言，清除覆盖后重新匹配系统偏好。
                    defaults.removeObject(forKey: Self.menuLanguagesKey)
                    let system = Self.preferredLanguage(in: defaults.stringArray(forKey: Self.menuLanguagesKey))
                    locale = system.flatMap(Choice.init(rawValue:))?.locale ?? .autoupdatingCurrent
                #else
                    locale = .autoupdatingCurrent
                #endif
            } else {
                defaults.set(selection.rawValue, forKey: Self.key)
                #if os(macOS)
                    // AppKit 在启动时读取应用语言，系统菜单不会跟随 SwiftUI 的 locale。
                    defaults.set([selection.rawValue], forKey: Self.menuLanguagesKey)
                #endif
                locale = selection.locale
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let choice = defaults.string(forKey: Self.key).flatMap(Choice.init(rawValue:)) ?? .system
        selection = choice
        locale = choice.locale
    }
}

extension String {
    @MainActor
    init(appLocalized resource: LocalizedStringResource) {
        // AppKit、UIKit 和模型中生成的字符串读不到 SwiftUI 的 locale 环境。
        var resource = resource
        resource.locale = AppLanguage.shared.locale
        self.init(localized: resource)
    }
}
