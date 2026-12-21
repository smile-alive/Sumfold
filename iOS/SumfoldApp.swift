import SwiftUI

@main
struct SumfoldApp: App {
    @State private var library = LibraryModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(\.locale, AppLanguage.shared.locale)
        }
    }
}
