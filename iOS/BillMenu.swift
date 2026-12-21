import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillMenu: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill
    let delete: () -> Void

    var body: some View {
        if let total = bill.total {
            Button("Copy Total \(total.formatted(precision: model.precision))", systemImage: "doc.on.doc") {
                model.copyTotal(of: bill)
            }
        }
        MoveToMenu(model: model, item: bill.url)
        ShareLink(item: model.share(of: bill.url), preview: SharePreview(bill.displayTitle))
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}
