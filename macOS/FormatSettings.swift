import AppKit
import KeyboardShortcuts

enum FormatSettings {
    static let autoFormatKey = "AutoFormat"
    static let shortcutKey = "FormatShortcut"
    /// 与 Xcode 的「重新缩进」相同，且不是会输入字符的组合键。
    static let defaultShortcut = KeyboardShortcuts.Shortcut(.i, modifiers: [.control])

    /// 没有存过时用默认快捷键，空字符串表示用户清除了快捷键。
    static func shortcut(from stored: String?) -> KeyboardShortcuts.Shortcut? {
        guard let stored else { return defaultShortcut }
        return try? JSONDecoder().decode(KeyboardShortcuts.Shortcut.self, from: Data(stored.utf8))
    }

    static func stored(_ shortcut: KeyboardShortcuts.Shortcut?) -> String {
        guard let shortcut, let data = try? JSONEncoder().encode(shortcut) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
