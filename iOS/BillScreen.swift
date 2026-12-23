import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillScreen: View {
    @Environment(LibraryModel.self) private var model
    /// 宽屏关账单时模型先清空文档，账单页还在滑出，这期间显示原来的内容。
    @State private var lastDocument: BillDocument?
    /// 分栏时才有：编辑器可以收起其余几栏。
    let fullScreen: Binding<Bool>?

    var body: some View {
        Group {
            if let document = model.document ?? lastDocument {
                DocumentScreen(document: document, fullScreen: fullScreen)
                    // 切换账单时重建编辑区和它的状态，隔离撤销历史、滚动位置和光标行结果。
                    .id(ObjectIdentifier(document))
            }
        }
        .onChange(of: model.document.map(ObjectIdentifier.init), initial: true) {
            if let document = model.document { lastDocument = document }
        }
    }
}

private struct DocumentScreen: View {
    @Environment(LibraryModel.self) private var model
    /// iPhone Duo 合上时系统把栏挪到右侧竖排，这时为非 nil。
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @State private var editor = EditorController()
    @State private var isConfirmingDelete = false
    let document: BillDocument
    let fullScreen: Binding<Bool>?

    /// 分栏时新建只在列表栏。竖排时新建进系统栏，和列表页在竖栏里的位置一致。
    private var newBillPlacement: BillBar.NewBillPlacement {
        if fullScreen != nil { .hidden } else if verticalEdge != nil { .toolbar } else { .bar }
    }

    private var showsSystemBottomBar: Bool {
        newBillPlacement != .bar && !editor.isEditing && !editor.isFinding
    }

    var body: some View {
        EditorView(
            document: document, controller: editor,
            takesFocus: model.newBillDocument == ObjectIdentifier(document), onError: model.reportSaveError
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.ratesModel.fiat.snapshot == nil {
                BuiltInRatesBanner(verticalEdge: verticalEdge)
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if !editor.isFinding, editor.isEditing || newBillPlacement == .bar {
                BillBar(
                    document: document, editor: editor, newBillPlacement: newBillPlacement,
                    verticalEdge: verticalEdge
                )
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
        // 栏里放不下时系统把按钮收进溢出菜单，分享按钮最先收进去。竖排时完成键在键盘上方的栏里。
        .toolbar {
            if let fullScreen {
                // 分栏时没有返回键，关掉账单后列表回到铺满整屏。
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close Bill", systemImage: "xmark") { model.selectedBill = nil }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button(
                        fullScreen.wrappedValue ? "Exit Full Screen" : "Full Screen",
                        systemImage: fullScreen.wrappedValue
                            ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                    ) {
                        withAnimation { fullScreen.wrappedValue.toggle() }
                    }
                }
            }
            if editor.isEditing, verticalEdge == nil {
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
            // 竖排时合计带金额，系统把它留在底部横排；新建是图标，进竖栏。两者由系统对齐。
            if showsSystemBottomBar {
                ToolbarItem(placement: .bottomBar) {
                    BillTotalMenu(total: document.evaluation.total, isIssueHeld: editor.totalIssueHeld)
                        .padding(.horizontal, 8)
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                if newBillPlacement == .toolbar {
                    ToolbarItem(placement: .bottomBar) {
                        Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                    }
                    .visibilityPriority(.high)
                }
            }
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
    /// 由账单页传入，理由同 BillBar.verticalEdge。
    let verticalEdge: HorizontalEdge?

    @ViewBuilder var body: some View {
        if verticalEdge == nil {
            button.background(.bar)
        } else {
            // 竖栏时顶部没有导航栏，通栏灰条像一条空导航栏，改成浮在内容上的卡片。
            // 顶部安全区落在竖栏首个按钮的上沿，卡片和按钮同高，就和它在同一行。
            button
                .frame(minHeight: 48)
                // 外屏四角圆角各不相同，按屏幕圆角同心取值。
                .glassEffect(in: .rect(corners: .concentric(minimum: 22)))
                // 左右和底部按键栏对齐。
                .padding(.leading, verticalEdge == .leading ? 0 : 20)
                .padding(.trailing, verticalEdge == .trailing ? 0 : 20)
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
    /// 接着硬件键盘时编辑也没有软键盘。
    private(set) var isKeyboardOnScreen = false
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

    func setKeyboardOnScreen(_ isOnScreen: Bool) {
        guard isOnScreen != isKeyboardOnScreen else { return }
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .keyboardSpring) {
            isKeyboardOnScreen = isOnScreen
        }
    }

    func setFinding(_ isFinding: Bool) {
        guard isFinding != self.isFinding else { return }
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .keyboardSpring) {
            self.isFinding = isFinding
        }
    }
}
