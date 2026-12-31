import SumfoldCore
import SumfoldLibrary
import SwiftUI

struct BillRow: View {
    @Environment(LibraryModel.self) private var model
    let bill: Bill
    let title: String
    let style: RowStyle
    let folder: String
    let isSelected: Bool

    var body: some View {
        BillRowLayout(
            title: title, amount: bill.total.map { model.formatted($0) }, date: style.date(of: bill),
            isSelected: isSelected
        ) {
            if bill.isDownloaded {
                BillRowDetail(showsFolder: style.showsFolder, folder: folder, preview: bill.preview)
            } else {
                NotDownloadedLabel()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
