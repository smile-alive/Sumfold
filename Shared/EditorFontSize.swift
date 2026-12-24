import SwiftUI

enum EditorFontSize {
    static let storageKey = "EditorFontPoints"
    static let step = 1
    #if os(macOS)
        static let range = 11...26
        static let defaultPoints = 13
    #else
        static let range = 12...22
        static let defaultPoints = UIDevice.isPad ? 18 : 16
    #endif

    static func clamped(_ points: Int) -> Int {
        min(max(points, range.lowerBound), range.upperBound)
    }

    static func increased(from points: Int) -> Int {
        clamped(points + step)
    }

    static func decreased(from points: Int) -> Int {
        clamped(points - step)
    }
}

struct FontSizeCommands: Commands {
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultPoints

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button(String(appLocalized: "Increase Font Size")) {
                fontSize = EditorFontSize.increased(from: fontSize)
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(fontSize >= EditorFontSize.range.upperBound)
            Button(String(appLocalized: "Decrease Font Size")) {
                fontSize = EditorFontSize.decreased(from: fontSize)
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(fontSize <= EditorFontSize.range.lowerBound)
            Button(String(appLocalized: "Reset Font Size")) {
                fontSize = EditorFontSize.defaultPoints
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(fontSize == EditorFontSize.defaultPoints)
            Divider()
        }
    }
}
