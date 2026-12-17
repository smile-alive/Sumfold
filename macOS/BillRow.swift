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
            if style.showsFolder {
                Label(folder, systemImage: "folder")
            } else {
                Text(bill.preview)
            }
        }
    }
}
