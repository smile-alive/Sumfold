import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillRow: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill
    let title: String
    let style: RowStyle
    let folder: String

    var body: some View {
        BillRowLayout(
            title: title, amount: bill.total?.formatted(precision: model.precision), date: style.date(of: bill)
        ) {
            if !bill.isDownloaded {
                NotDownloadedLabel()
            } else if style.showsFolder {
                Label(folder, systemImage: "folder")
            } else {
                Text(bill.preview)
            }
        }
    }
}
