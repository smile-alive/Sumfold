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
            takesFocus: model.newBillDocument == ObjectIdentifier(document), onError: model.reportSaveError
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.ratesModel.source == .builtIn {
                BuiltInRatesBanner()
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            BillBar(document: document, editor: editor)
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
    func insert(_ token: String, spaced: Bool) { textView?.insert(token, spaced: spaced) }
    func insertHeader() { textView?.insertHeader() }
    func insertParentheses() { textView?.insertParentheses() }
    func formatBill() { textView?.applyFormatting() }
    func find() { textView?.findInteraction?.presentFindNavigator(showingReplace: false) }
}
