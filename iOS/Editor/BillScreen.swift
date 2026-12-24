import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillScreen: View {
    @Environment(LibraryModel.self) private var model
    /// iPhone Duo 合上时系统把栏挪到右侧竖排，这时为非 nil。
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editor = EditorController()
    @Environment(\.isSplit) private var isSplit
    @State private var bottomSafeArea: CGFloat = 0
    let document: BillDocument
    /// 分栏时左栏收起了，顶部多出一行放展开按钮。
    let isLibraryHidden: Bool

    /// `HidesRatesBanner` 只来自启动参数，供 `make screenshots` 使用。
    private var needsRatesBanner: Bool {
        model.ratesModel.fiat.snapshot == nil && !UserDefaults.standard.bool(forKey: "HidesRatesBanner")
    }
    /// iPhone 横屏，或者竖栏时左栏收起，顶栏中间空着，提示放进去，不另占一行。辅助功能大字号放不下。
    private var isBannerInTopBar: Bool {
        guard !dynamicTypeSize.isAccessibilitySize else { return false }
        return verticalEdge == nil ? verticalSizeClass == .compact : isLibraryHidden
    }

    /// 分栏时新建只在列表栏。竖排时新建进系统栏，和列表页在竖栏里的位置一致。
    private var newBillPlacement: BillBar.NewBillPlacement {
        if isSplit { .hidden } else if verticalEdge != nil { .toolbar } else { .bar }
    }

    /// 文本容器左侧自带 5pt 留白，要对齐时左边距减去它。
    private var editorInsets: UIEdgeInsets {
        if verticalEdge == .leading {
            // 正文和卡片里的文字对齐，结果和卡片右沿对齐。
            UIEdgeInsets(top: 0, left: 11, bottom: 0, right: 20)
        } else if isSplit {
            // 和上下两排系统按钮对齐。
            UIEdgeInsets(top: 0, left: 15, bottom: 0, right: 20)
        } else {
            UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        }
    }

    var body: some View {
        EditorView(
            document: document, controller: editor,
            takesFocus: model.newBillDocument == ObjectIdentifier(document),
            sideInsets: editorInsets, onError: model.reportSaveError
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            if needsRatesBanner, !isBannerInTopBar {
                BuiltInRatesBanner(verticalEdge: verticalEdge)
                    // 展开左栏时等顶栏的展开按钮淡出再出现，否则两者叠在一起。
                    .transition(.asymmetric(insertion: .opacity.animation(.smooth.delay(0.2)), removal: .identity))
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if !editor.isFinding {
                BillBar(
                    document: document, editor: editor, newBillPlacement: newBillPlacement,
                    verticalEdge: verticalEdge, bottomSafeArea: bottomSafeArea
                )
                .frame(maxWidth: ResultColumn.maxContentWidth + 40)
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
        }
        .background {
            Color.clear
                .onGeometryChange(for: CGFloat.self) {
                    $0.safeAreaInsets.bottom
                } action: {
                    bottomSafeArea = $0
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .navigationBarTitleDisplayMode(.inline)
        .focusedSceneValue(editor)
        // 栏里放不下时系统把按钮收进溢出菜单，分享按钮最先收进去。竖排时完成键在键盘上方的栏里。
        .toolbar {
            if needsRatesBanner, isBannerInTopBar {
                ToolbarItem(placement: .principal) {
                    BuiltInRatesBanner(verticalEdge: verticalEdge, isInTopBar: true).environment(model)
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
            if UIDevice.isPad {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Copy Line Result", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        if let result = editor.editingLineResult { model.copy(result) }
                    }
                    .disabled(editor.editingLineResult == nil)
                    formatButton
                    findButton
                }
            }
            // 不另外套一层省略号菜单，否则放不下时会菜单套菜单。
            ToolbarOverflowMenu { menu(document) }
            // 编辑时只隐藏，不移除：系统底栏正在显示或隐藏时开合 iPhone Duo，会一直停在隐藏状态。
            if newBillPlacement == .toolbar {
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    if editor.isEditing {
                        // 系统栏不理会按钮的 opacity，只能换成透明占位。
                        Color.clear.frame(width: 44, height: 44)
                    } else {
                        Button("New Bill", systemImage: "square.and.pencil") { model.newBill() }
                    }
                }
                .sharedBackgroundVisibility(editor.isEditing ? .hidden : .automatic)
                .visibilityPriority(.high)
            }
        }
    }

    private var formatButton: some View {
        Button("Format Bill", systemImage: "text.alignleft") { editor.formatBill() }
    }

    private var findButton: some View {
        Button("Find in Bill", systemImage: "magnifyingglass") { editor.find() }
    }

    @ViewBuilder private func menu(_ document: BillDocument) -> some View {
        Section {
            if let total = document.evaluation.total.fileTotal {
                Button("Copy Total \(total.formatted(precision: model.precision))", systemImage: "doc.on.doc") {
                    model.copy(total.result(precision: model.precision))
                }
            }
            if !UIDevice.isPad, let result = editor.cursorLineResult {
                Button("Copy Line Result \(result)", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    model.copy(result)
                }
            }
        }
        if !UIDevice.isPad {
            Section {
                formatButton
                findButton
            }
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
    @Environment(\.isSplit) private var isSplit
    @State private var isShown = false
    /// 由账单页传入，理由同 BillBar.verticalEdge。
    let verticalEdge: HorizontalEdge?
    var isInTopBar = false

    @ViewBuilder var body: some View {
        if isInTopBar {
            // 转成横屏时系统仍按竖屏的宽度给，文字会被截断。
            card.fixedSize()
                // 收起左栏时顶栏从右边滑进来，先压在状态栏上，等它就位再淡入。
                .opacity(isShown ? 1 : 0)
                .onAppear { withAnimation(.smooth.delay(0.2)) { isShown = true } }
        } else if verticalEdge == nil {
            button.background(.bar)
        } else {
            // 竖栏时顶部没有导航栏，通栏灰条像一条空导航栏，改成浮在内容上的卡片。
            // 顶部安全区落在竖栏首个按钮的上沿，卡片和按钮同高，就和它在同一行。
            // 左右和底部按键栏对齐。
            card.horizontalPadding(beside: verticalEdge)
        }
    }

    private var card: some View {
        button
            // 和同一行的系统按钮同高，竖栏时按钮大一号。
            .frame(minHeight: verticalEdge == nil ? 44 : 48)
            // 外屏四角圆角各不相同，按屏幕圆角同心取值。
            .glassEffect(in: .rect(corners: .concentric(minimum: 22)))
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
            .padding(.horizontal, isSplit ? 20 : 16)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .wholePointHeight()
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
    /// 不显示金额的按钮和菜单命令用它：没在编辑时看不到光标，不知道拷贝的是哪一行。
    var editingLineResult: String? { isEditing ? cursorLineResult : nil }
    var totalIssueHeld = false
    @ObservationIgnored weak var textView: EditorTextView?

    func endEditing() { textView?.resignFirstResponder() }
    func insert(_ token: String, spaced: Bool) { textView?.insert(token, spaced: spaced) }
    func insertHeader() { textView?.insertHeader() }
    func insertParentheses() { textView?.insertParentheses() }
    func formatBill() { textView?.applyFormatting() }
    func find() { textView?.find(nil) }

    /// 从菜单栏分享。面板从正文右上角弹出，靠近顶栏的分享按钮。
    func share(_ bill: BillShare, title: String) {
        guard let textView, let root = textView.window?.rootViewController, root.presentedViewController == nil
        else { return }
        let provider = NSItemProvider()
        provider.register(bill)
        provider.suggestedName = title
        let configuration = UIActivityItemsConfiguration(itemProviders: [provider])
        configuration.metadataProvider = { $0 == .title ? title : nil }
        let panel = UIActivityViewController(activityItemsConfiguration: configuration)
        panel.popoverPresentationController?.sourceView = textView
        panel.popoverPresentationController?.sourceRect = CGRect(
            x: textView.bounds.maxX - 20, y: textView.bounds.minY + textView.safeAreaInsets.top, width: 1, height: 1)
        root.present(panel, animated: true)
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
