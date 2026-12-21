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
                Section("General") {
                    LanguagePicker()
                }
                Section {
                    LabeledContent("Location") {
                        if model.rootStore.isUsingAppFolder {
                            Text("Default Folder")
                        } else {
                            Text(verbatim: model.root?.lastPathComponent ?? "")
                        }
                    }
                    Button("Choose Folder…") { isChoosingRoot = true }
                    if !model.rootStore.isUsingAppFolder {
                        Button("Use Default Folder") { model.useAppFolder() }
                    }
                } header: {
                    Text("Library")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let chooseError {
                            Text(chooseError)
                        }
                        Text(
                            "Bills are stored as .sumfold files. Choose a folder in iCloud Drive to sync with your Mac."
                        )
                    }
                }
                CalculationSections()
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
                case .success(let url): Task { chooseError = await model.chooseRoot(url) }
                case .failure(let error): chooseError = error.localizedDescription
                }
            }
        }
    }
}
