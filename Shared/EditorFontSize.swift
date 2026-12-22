import Foundation

enum EditorFontSize {
    static let storageKey = "EditorFontPoints"
    static let step = 1
    #if os(macOS)
        static let range = 11...26
        static let defaultPoints = 13
    #else
        static let range = 12...22
        static let defaultPoints = 16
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
