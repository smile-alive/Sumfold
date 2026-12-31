import SumfoldCore
import SumfoldLibrary
import SwiftUI

struct BillMenu: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill
    let delete: () -> Void

    var body: some View {
        if let total = bill.total {
            Button("Copy Total \(model.formatted(total))", systemImage: "doc.on.doc") { model.copy(total) }
        }
        MoveToMenu(model: model, item: bill.url)
        ShareLink(item: model.share(of: bill.url), preview: SharePreview(bill.displayTitle))
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}
