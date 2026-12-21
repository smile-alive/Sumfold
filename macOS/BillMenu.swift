import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillMenu: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill

    var body: some View {
        if let total = bill.total {
            Button("Copy Total \(total.formatted(precision: model.precision))") { model.copyTotal(of: bill) }
        } else {
            Button("Copy Total") {}
                .disabled(true)
        }
        Divider()
        ItemActions(model: model, item: .bill(bill.url))
    }
}
