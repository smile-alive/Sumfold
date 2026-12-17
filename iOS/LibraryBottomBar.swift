import SumfoldLibrary
import SwiftUI

/// 底部栏照「备忘录」：左边搜索，右边新建。
struct LibraryBottomBar: ToolbarContent {
    let model: LibraryModel

    var body: some ToolbarContent {
        DefaultToolbarItem(kind: .search, placement: .bottomBar)
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                .disabled(model.tree == nil)
        }
    }
}
