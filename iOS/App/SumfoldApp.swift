import SwiftUI

@main
struct SumfoldApp: App {
    @State private var library = LibraryModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(\.locale, AppLanguage.shared.locale)
                .limitedTypeSize()
        }
        .commands { AppCommands(library: library) }
    }
}

extension View {
    func limitedTypeSize() -> some View {
        dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

extension UIDevice {
    /// iPhone Duo 展开时也是 false。
    static let isPad = current.userInterfaceIdiom == .pad
}
