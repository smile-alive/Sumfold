import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillRow: View {
    let bill: Bill
    let title: String
    let style: RowStyle
    let folder: String

    var body: some View {
        BillRowLayout(title: title, amount: bill.total?.result, date: style.date(of: bill)) {
            BillRowDetail(showsFolder: style.showsFolder, folder: folder, preview: bill.preview)
        }
        .accessibilityElement(children: .combine)
    }
}
