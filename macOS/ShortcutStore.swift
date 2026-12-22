import AppKit
import KeyboardShortcuts
import Observation
import SwiftUI

extension KeyboardShortcuts.Name {
    static let toggleApp = Self("ToggleApp")
}

enum AppShortcut: String, CaseIterable, Identifiable {
    case formatBill = "FormatShortcut"
    case toggleComment = "ToggleCommentShortcut"
    case toggleHeader = "ToggleHeaderShortcut"
    case insertSum = "InsertSumShortcut"
    case copyLineResult = "CopyLineResultShortcut"
    case copyTotal = "CopyTotalShortcut"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .formatBill: String(appLocalized: "Format Bill")
        case .toggleComment: String(appLocalized: "Toggle Comment")
        case .toggleHeader: String(appLocalized: "Toggle Header")
        case .insertSum: String(appLocalized: "Insert Sum")
        case .copyLineResult: String(appLocalized: "Copy Line Result")
        case .copyTotal: String(appLocalized: "Copy Total")
        }
    }

    var defaultShortcut: KeyboardShortcuts.Shortcut? {
        switch self {
        case .formatBill: KeyboardShortcuts.Shortcut(.i, modifiers: [.control])
        case .toggleComment: KeyboardShortcuts.Shortcut(.slash, modifiers: [.command])
        case .toggleHeader: nil
        case .insertSum: nil
        case .copyLineResult: KeyboardShortcuts.Shortcut(.c, modifiers: [.command, .shift])
        case .copyTotal: KeyboardShortcuts.Shortcut(.c, modifiers: [.command, .option])
        }
    }
}

@Observable
final class ShortcutStore {
    static let shared = ShortcutStore()
    static let autoFormatKey = "AutoFormat"

    private let defaults: UserDefaults
    private var values: [AppShortcut: KeyboardShortcuts.Shortcut?]
    private var hasGlobalShortcut: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = Dictionary(
            uniqueKeysWithValues: AppShortcut.allCases.map { ($0, Self.load($0, from: defaults)) }
        )
        hasGlobalShortcut = KeyboardShortcuts.getShortcut(for: .toggleApp) != nil
    }

    func shortcut(for action: AppShortcut) -> KeyboardShortcuts.Shortcut? {
        values[action] ?? nil
    }

    func swiftUIShortcut(for action: AppShortcut) -> KeyboardShortcut? {
        shortcut(for: action)?.toSwiftUI
    }

    func set(_ shortcut: KeyboardShortcuts.Shortcut?, for action: AppShortcut) {
        values[action] = shortcut
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(String(decoding: data, as: UTF8.self), forKey: action.rawValue)
        } else {
            defaults.set("", forKey: action.rawValue)
        }
    }

    func conflict(for shortcut: KeyboardShortcuts.Shortcut, excluding action: AppShortcut) -> AppShortcut? {
        AppShortcut.allCases.first { $0 != action && values[$0] == shortcut }
    }

    func refreshGlobalShortcut() {
        hasGlobalShortcut = KeyboardShortcuts.getShortcut(for: .toggleApp) != nil
    }

    var hasCustomShortcuts: Bool {
        hasGlobalShortcut || AppShortcut.allCases.contains { values[$0] != $0.defaultShortcut }
    }

    func resetAll() {
        for action in AppShortcut.allCases {
            defaults.removeObject(forKey: action.rawValue)
            values[action] = action.defaultShortcut
        }
        KeyboardShortcuts.reset(.toggleApp)
        hasGlobalShortcut = false
    }

    private static func load(_ action: AppShortcut, from defaults: UserDefaults) -> KeyboardShortcuts.Shortcut? {
        guard let stored = defaults.string(forKey: action.rawValue) else { return action.defaultShortcut }
        return try? JSONDecoder().decode(KeyboardShortcuts.Shortcut.self, from: Data(stored.utf8))
    }
}
