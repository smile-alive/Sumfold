import SumfoldLibrary
import SwiftUI

struct ShareButton: View {
    @Environment(LibraryModel.self) private var model
    let bill: URL?

    var body: some View {
        if let bill {
            ShareLink(
                item: model.share(of: bill),
                preview: SharePreview(bill.deletingPathExtension().lastPathComponent))
        } else {
            Button("Share", systemImage: "square.and.arrow.up") {}
                .disabled(true)
        }
    }
}
