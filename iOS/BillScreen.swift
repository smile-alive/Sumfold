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
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editor = EditorController()
    let document: BillDocument

    private var needsRatesBanner: Bool { model.ratesModel.fiat.snapshot == nil }
    /// 横屏时顶栏中间空着，提示放进去，不另占一行。辅助功能大字号放不下。
    private var isBannerInTopBar: Bool {
        !dynamicTypeSize.isAccessibilitySize && verticalSizeClass == .compact
    }

    var body: some View {
        EditorView(
            document: document, controller: editor,
            takesFocus: model.newBillDocument == ObjectIdentifier(document), onError: model.reportSaveError
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            if needsRatesBanner, !isBannerInTopBar {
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
        // 栏里放不下时系统把按钮收进溢出菜单。分享按钮最先收进去，完成键一直留在栏里。
        .toolbar {
            if needsRatesBanner, isBannerInTopBar {
                ToolbarItem(placement: .principal) {
                    BuiltInRatesBanner(isInTopBar: true).environment(model)
                }
            }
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
            // 不弹确认，删错了用提示条撤销，和列表里删除一样。
            Button("Delete", systemImage: "trash", role: .destructive) {
                model.trashBill(document.url, title: document.displayTitle)
            }
        }
    }
}

private struct BuiltInRatesBanner: View {
    @Environment(LibraryModel.self) private var model
    var isInTopBar = false

    @ViewBuilder var body: some View {
        if isInTopBar {
            // 转成横屏时系统仍按竖屏的宽度给，文字会被截断。
            button.glassEffect(in: .capsule).fixedSize()
        } else {
            button.background(.bar)
        }
    }

    private var button: some View {
        let date = ExchangeRates.builtIn.timestamp.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted).locale(AppLanguage.shared.locale))
        // 整条提示都能点，因为「设置」两个字本身不到 44pt。
        return Button {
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
