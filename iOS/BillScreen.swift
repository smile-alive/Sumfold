import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillScreen: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        if let document = model.document {
            DocumentScreen(document: document)
                // 切换账单时重建编辑区和它的状态，隔离撤销历史、滚动位置和光标行结果。
                .id(ObjectIdentifier(document))
        }
    }
}

private struct DocumentScreen: View {
    @Environment(LibraryModel.self) private var model
    @State private var editor = EditorController()
    @State private var isConfirmingDelete = false
    let document: BillDocument

    var body: some View {
        EditorView(
            document: document, controller: editor,
            takesFocus: model.newBillDocument == ObjectIdentifier(document),
            displayCurrency: model.currency, onError: model.reportSaveError
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.ratesModel.source == .builtIn {
                BuiltInRatesBanner()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // 工具栏菜单弹出的 confirmationDialog 在 iPhone 上会画成指向菜单的气泡，这里用居中弹窗。
        .alert("Delete “\(document.displayTitle)”?", isPresented: $isConfirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                model.trashBill(document.url, title: document.displayTitle)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: model.share(of: document.url), preview: SharePreview(document.displayTitle))
                Menu("More", systemImage: "ellipsis") { menu(document) }
            }
            if editor.isEditing {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", systemImage: "checkmark") { editor.endEditing() }
                        .buttonStyle(.glassProminent)
                }
            }
            ToolbarItem(placement: .bottomBar) {
                TotalLabel(total: document.evaluation.total, isIssueHeld: editor.totalIssueHeld)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
            }
        }
    }

    @ViewBuilder private func menu(_ document: BillDocument) -> some View {
        if let total = document.evaluation.total.fileTotal {
            Button("Copy Total \(total.result)", systemImage: "doc.on.doc") { model.copy(total.result) }
        }
        if let result = editor.cursorLineResult {
            Button("Copy Line Result \(result)", systemImage: "text.line.first.and.arrowtriangle.forward") {
                model.copy(result)
            }
        }
        Button("Format Bill", systemImage: "text.alignleft") { editor.formatBill() }
        Button("Find in Bill", systemImage: "magnifyingglass") { editor.find() }
        MoveToMenu(model: model, item: document.url)
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
    }
}

private struct TotalLabel: View {
    let total: BillTotal
    /// 合计错误随行内提示一起延迟，规则见 `HintDelay`。
    let isIssueHeld: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("Total")
                .foregroundStyle(.secondary)
            switch total {
            case .value(let total):
                Text(total.result)
                    .monospacedDigit()
                    .fontWeight(.semibold)
            case .cannotCalculate where !isIssueHeld:
                Text(LineIssue.cannotCalculate.hint)
                    .foregroundStyle(.secondary)
            case .cannotCalculate, .empty:
                EmptyView()
            }
        }
        .lineLimit(1)
        // 金额很长时缩小字号，不挤掉右边的新建按钮。
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct BuiltInRatesBanner: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        let date = ExchangeRates.builtIn.timestamp.formatted(date: .abbreviated, time: .omitted)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
            Text("Exchange rates are not updating. Currency conversion uses built-in rates (\(date)).")
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Settings") { model.isShowingSettings = true }
                .font(.footnote.weight(.semibold))
        }
        .font(.footnote)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// 菜单和导航栏按钮通过它操作编辑区。
@Observable
final class EditorController {
    var isEditing = false
    var cursorLineResult: String?
    var totalIssueHeld = false
    @ObservationIgnored weak var textView: EditorTextView?

    func endEditing() { textView?.resignFirstResponder() }
    func formatBill() { textView?.applyFormatting() }
    func find() { textView?.findInteraction?.presentFindNavigator(showingReplace: false) }
}
