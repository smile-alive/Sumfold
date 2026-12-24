import SumfoldLibrary
import SwiftUI

struct FolderMenu: View {
    @Environment(LibraryModel.self) private var model
    let folder: URL
    let delete: () -> Void

    var body: some View {
        Button("New Bill", systemImage: "square.and.pencil") { model.newBill(in: folder) }
        Button("New Folder…", systemImage: "folder.badge.plus") { model.newFolder(in: folder) }
        Divider()
        Button("Rename…", systemImage: "pencil") { model.beginRename(folder) }
        MoveToMenu(model: model, item: folder)
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
    }
}
