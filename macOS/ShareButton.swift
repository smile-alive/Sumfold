import SumfoldLibrary
import SwiftUI

/// 工具栏和「文件」菜单共用。菜单栏拿不到视图环境，模型和界面语言都不从环境取。
struct ShareButton: View {
    let model: LibraryModel
    let bill: URL?

    var body: some View {
        let title = String(appLocalized: "Share")
        if let bill {
            ShareLink(
                title, item: model.share(of: bill),
                preview: SharePreview(bill.deletingPathExtension().lastPathComponent))
        } else {
            Button(title, systemImage: "square.and.arrow.up") {}
                .disabled(true)
        }
    }
}
