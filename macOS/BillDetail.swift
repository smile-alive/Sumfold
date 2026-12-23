import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillDetail: View {
    @Environment(LibraryModel.self) private var model
    let isInGallery: Bool

    var body: some View {
        let document = model.document
        Group {
            if let document {
                BillEditor(document: document)
                    // 切换账单时隔离撤销历史、滚动位置和延迟提示。
                    .id(ObjectIdentifier(document))
            } else {
                Color.clear
            }
        }
        // 留空以免画廊打开账单后工具栏显示应用名。
        .navigationTitle("")
        .toolbar {
            if isInGallery {
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left") { model.galleryDocument = nil }
                        .help("Back to Gallery")
                }
            }
            // 文件菜单已绑定 Cmd+N，重复绑定会产生歧义。
            ToolbarItem {
                Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                    .disabled(model.tree == nil)
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                ShareButton(model: model, bill: document?.url)
                Menu("More", systemImage: "ellipsis") {
                    if let document {
                        BillEditorMenu(document: document)
                    }
                }
                .menuIndicator(.hidden)
                .disabled(document == nil)
            }
        }
    }
}

struct BillEditorMenu: View {
    @Environment(LibraryModel.self) private var model
    let document: BillDocument

    var body: some View {
        if let total = document.evaluation.total.fileTotal {
            Button("Copy Total \(total.formatted(precision: model.precision))") {
                model.copy(total.result(precision: model.precision))
            }
        } else {
            Button("Copy Total") {}
                .disabled(true)
        }
        Divider()
        Button("Move to Trash", role: .destructive) { model.trash(document.url) }
    }
}
