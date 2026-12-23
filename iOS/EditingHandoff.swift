import SumfoldLibrary
import UIKit

/// iPhone Duo 开合时编辑区整个重建，新的建好时旧的还在编辑，从这里接过光标。
/// 弱引用：旧编辑区释放或结束编辑后，不会把键盘带到之后打开的账单上。
final class EditingHandoff {
    private weak var document: BillDocument?
    private weak var textView: UITextView?

    func beginEditing(_ textView: UITextView, document: BillDocument) {
        self.textView = textView
        self.document = document
    }

    func selection(continuing document: BillDocument) -> NSRange? {
        guard let textView, textView.isFirstResponder, self.document === document else { return nil }
        return textView.selectedRange
    }
}
