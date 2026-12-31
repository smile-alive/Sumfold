import SumfoldCore
import SumfoldLibrary
import SwiftUI

struct BillMenu: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill

    var body: some View {
        if let total = bill.total {
            Button("Copy Total \(model.formatted(total))") { model.copy(total) }
            Divider()
        }
        ItemActions(model: model, item: .bill(bill.url))
    }
}
