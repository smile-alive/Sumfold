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
            if model.ratesModel.fiat.snapshot == nil {
                BuiltInRatesBanner()
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if !editor.isFinding {
                BillBar(document: document, editor: editor)
                    .transition(.opacity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // 工具栏菜单弹出的 confirmationDialog 在 iPhone 上会画成指向菜单的气泡，这里用居中弹窗。
        .alert("Delete \"\(document.displayTitle)\"?", isPresented: $isConfirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                model.trashBill(document.url, title: document.displayTitle)
            }
        }
        // 栏里放不下时系统把按钮收进溢出菜单。分享按钮最先收进去，完成键一直留在栏里。
        .toolbar {
            if editor.isEditing {
                ToolbarItem(placement: .topBarPinnedTrailing) {
                    Button("Done", systemImage: "checkmark") { editor.endEditing() }
                        .buttonStyle(.glassProminent)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: model.share(of: document.url), preview: SharePreview(document.displayTitle))
            }
            .visibilityPriority(.low)
            // 不另外套一层省略号菜单，否则放不下时会菜单套菜单。
            ToolbarOverflowMenu { menu(document) }
        }
    }

    @ViewBuilder private func menu(_ document: BillDocument) -> some View {
        Section {
            if let total = document.evaluation.total.fileTotal {
                Button("Copy Total \(total.formatted(precision: model.precision))", systemImage: "doc.on.doc") {
                    model.copy(total.result(precision: model.precision))
                }
            }
            if let result = editor.cursorLineResult {
                Button("Copy Line Result \(result)", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    model.copy(result)
                }
            }
        }
        Section {
            Button("Format Bill", systemImage: "text.alignleft") { editor.formatBill() }
            Button("Find in Bill", systemImage: "magnifyingglass") { editor.find() }
        }
        Section {
            MoveToMenu(model: model, item: document.url)
            Button("Delete…", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
        }
    }
}

private struct BuiltInRatesBanner: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        let date = ExchangeRates.builtIn.timestamp.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted).locale(AppLanguage.shared.locale))
        // 整条提示都能点，因为「设置」两个字本身不到 44pt。
        Button {
            model.isShowingSettings = true
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                Text("Using built-in fiat rates (\(date)).")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Settings")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
            }
            .font(.footnote)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(.bar)
    }
}

/// 菜单和导航栏按钮通过它操作编辑区。
@Observable
final class EditorController {
    var isEditing = false
    /// 查找栏贴在键盘上方，底栏这时会叠在它上面，所以藏起来。
    private(set) var isFinding = false
    var cursorLineResult: String?
    var totalIssueHeld = false
    @ObservationIgnored weak var textView: EditorTextView?

    func endEditing() { textView?.resignFirstResponder() }
    func insert(_ token: String, spaced: Bool) { textView?.insert(token, spaced: spaced) }
    func insertHeader() { textView?.insertHeader() }
    func insertParentheses() { textView?.insertParentheses() }
    func formatBill() { textView?.applyFormatting() }
    func find() {
        setFinding(true)
        textView?.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func setFinding(_ isFinding: Bool) {
        guard isFinding != self.isFinding else { return }
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .keyboardSpring) {
            self.isFinding = isFinding
        }
    }
}
