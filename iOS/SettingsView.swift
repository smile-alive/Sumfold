import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultPoints
    @State private var isChoosingRoot = false
    @State private var chooseError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("General") {
                    LanguagePicker()
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Editor Font Size") {
                            Text(verbatim: "\(EditorFontSize.clamped(fontSize)) pt")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(EditorFontSize.clamped(fontSize)) },
                                set: { fontSize = EditorFontSize.clamped(Int($0.rounded())) }),
                            in: Double(EditorFontSize.range.lowerBound)...Double(EditorFontSize.range.upperBound),
                            step: Double(EditorFontSize.step)
                        ) {
                            Text("Editor Font Size")
                        } minimumValueLabel: {
                            Image(systemName: "textformat.size.smaller")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        } maximumValueLabel: {
                            Image(systemName: "textformat.size.larger")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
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
                Task {
                    do {
                        try await model.chooseRoot(try result.get())
                        chooseError = nil
                    } catch {
                        chooseError = LibraryModel.message(for: error)
                    }
                }
            }
        }
    }
}
