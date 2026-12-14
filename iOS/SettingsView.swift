import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isChoosingRoot = false
    @State private var chooseError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Location") {
                        if model.rootStore.isUsingAppFolder {
                            Text("Sumfold's Own Folder")
                        } else {
                            Text(verbatim: model.root?.lastPathComponent ?? "")
                        }
                    }
                    Button("Choose Folder…") { isChoosingRoot = true }
                    if !model.rootStore.isUsingAppFolder {
                        Button("Use Sumfold's Own Folder") { model.useAppFolder() }
                    }
                } header: {
                    Text("Library")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let chooseError {
                            Text(chooseError)
                        }
                        Text(
                            "Each subfolder is a folder in Sumfold, and each .sumfold file is a bill. Choose a folder in iCloud Drive to share bills with your Mac."
                        )
                    }
                }
                CalculationSections()
                Section {
                    NavigationLink("Toolbar Currencies") { KeyboardCurrencyPicker() }
                } footer: {
                    Text("Currency keys in the toolbar above the keyboard, in the order you set.")
                }
                Section {
                    NavigationLink("Exchange Rates") {
                        Form { RatesSections() }
                            .navigationTitle("Exchange Rates")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .fileImporter(isPresented: $isChoosingRoot, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): chooseError = model.chooseRoot(url)
                case .failure(let error): chooseError = error.localizedDescription
                }
            }
        }
    }
}
