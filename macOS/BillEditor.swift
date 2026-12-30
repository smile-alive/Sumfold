import SumfoldCore
import SumfoldLibrary
import SwiftUI

struct BillEditor: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultPoints
    let document: BillDocument
    @State private var totalIssueHeld = false
    @State private var isEditing = false

    var body: some View {
        let evaluation = document.evaluation
        VStack(spacing: 0) {
            if model.ratesModel.fiat.snapshot == nil {
                BuiltInRatesBanner()
                Divider()
            }
            EditorView(
                document: document, fontSize: fontSize,
                takesFocus: [model.newBillDocument, model.galleryDocument].contains(ObjectIdentifier(document)),
                onError: model.reportSaveError, onTotalIssueHeldChange: { totalIssueHeld = $0 },
                onFocusChange: { isEditing = $0 })
            Divider()
            HStack {
                Text("Total")
                    .foregroundStyle(.secondary)
                    // 金额很长时只缩金额。
                    .layoutPriority(1)
                Spacer()
                switch evaluation.total {
                case .value(let total):
                    let formatted = total.formatted(precision: model.precision)
                    Text(formatted)
                        .monospacedDigit()
                        .lineLimit(1)
                        // 金额少一位就成了另一个数，只能整体缩小。
                        .minimumScaleFactor(0.1)
                        .textSelection(.enabled)
                        .help(formatted)
                case .cannotCalculate where !totalIssueHeld:
                    Text(LineIssue.cannotCalculate.hint)
                        .foregroundStyle(.secondary)
                case .cannotCalculate, .empty:
                    EmptyView()
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16)
            // 正文限宽居中时，合计仍和结果列对齐。
            .frame(maxWidth: ResultColumn.maxContentWidth + 2 * EditorTextView.inset)
            .frame(height: 32)
        }
        .focusedSceneValue(\.isEditingBill, isEditing)
    }
}

extension FocusedValues {
    /// 编辑区是第一响应者时为 true，作用于编辑区的菜单命令据此启用。
    @Entry var isEditingBill: Bool?
}
