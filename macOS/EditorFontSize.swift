import CoreGraphics

enum EditorFontSize: String, CaseIterable {
    case small, medium, large, dynamic

    static let storageKey = "EditorFontSize"
    static let defaultValue = EditorFontSize.small

    func pointSize(forWidth width: CGFloat) -> CGFloat {
        switch self {
        case .small: 13
        case .medium: 15
        case .large: 17
        case .dynamic:
            switch width {
            case ...400: 14
            case ...600: 13
            case ...800: 15
            default: 17
            }
        }
    }
}
