import SumfoldLibrary
import SwiftUI

struct ItemActions: View {
    let model: LibraryModel
    let item: LibraryItem

    var body: some View {
        if let folder = item.folder {
            Button("Rename…") { model.beginRename(folder) }
        }
        MoveToMenu(model: model, item: item.url)
        Button("Export…") { model.exportItem(item.url) }
        Divider()
        Button("Move to Trash", role: .destructive) { model.trash(item.url) }
    }
}

extension FocusedValues {
    /// 编辑区获得焦点时为 nil，保留 Cmd+Delete 删除到行首的行为。
    @Entry var libraryItem: LibraryItem?
}
