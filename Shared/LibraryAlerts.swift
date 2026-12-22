import SwiftUI

extension View {
    /// 主窗口的命名框、错误提示和未保存提示，两端共用。
    func libraryAlerts() -> some View {
        modifier(LibraryAlerts())
    }
}

private struct LibraryAlerts: ViewModifier {
    @Environment(LibraryModel.self) private var model
    /// 记下是哪一次命名输入的，下次打开命名框时不会带出上次的文字。
    @State private var typedName: (naming: FolderNaming.ID, text: String)?

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .alert(folderNamingTitle, item: $model.folderNaming) { naming in
                let name = name(for: naming)
                TextField("Name", text: name)
                Button(commitTitle(for: naming)) { model.commitFolderName(name.wrappedValue, for: naming.action) }
                    .disabled(name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            }
            .alert(model.failure?.title ?? "", item: $model.failure) { _ in
                Button("OK") {}
            } message: { failure in
                Text(failure.message)
            }
            .alert("Your latest changes to this bill couldn't be saved.", item: $model.unsavedSwitch) { unsaved in
                Button("Discard Changes", role: .destructive) { model.discardUnsavedChanges(andOpen: unsaved.target) }
                Button("Cancel", role: .cancel) {}
            } message: { unsaved in
                Text(unsaved.message)
            }
    }

    private func name(for naming: FolderNaming) -> Binding<String> {
        Binding(
            get: {
                guard let typedName, typedName.naming == naming.id else { return naming.suggestedName }
                return typedName.text
            },
            set: { typedName = (naming.id, $0) })
    }

    private var folderNamingTitle: LocalizedStringKey {
        if case .create = model.folderNaming?.action { "New Folder" } else { "Rename" }
    }

    private func commitTitle(for naming: FolderNaming) -> LocalizedStringKey {
        if case .create = naming.action { "Create" } else { "Rename" }
    }
}
