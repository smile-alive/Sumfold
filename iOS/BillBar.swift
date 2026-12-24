import SumfoldEngine
import SumfoldLibrary
import SwiftUI

/// 照备忘录，浏览和编辑共用一条底栏，编辑时随键盘升起。
/// 中文键盘要切到符号层才能打出这些符号，所以放进栏里。
struct BillBar: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.locale) private var locale
    @AppStorage(KeyboardCurrencies.key) private var keyboardCurrencies = KeyboardCurrencies.defaultValue
    /// 两种状态同高，键盘起落时底栏只移动，高度不变。
    @ScaledMetric(relativeTo: .title3) private var height: CGFloat = 48
    @Namespace private var glass
    /// 币种在栏内换层，不用系统菜单：菜单从键盘栏弹出时，iPhone 镜像里位置会错。
    @State private var showsCurrencies = false
    @State private var isEditingCurrencies = false
    let document: BillDocument
    let editor: EditorController
    let newBillPlacement: NewBillPlacement
    /// 由账单页传入：收起左栏的动画中，这条栏自己读到的会暂时变成 nil。
    let verticalEdge: HorizontalEdge?
    /// 不含键盘。
    let bottomSafeArea: CGFloat

    enum NewBillPlacement {
        /// 在这条栏里，编辑时变形为符号键。
        case bar
        /// 在系统竖栏里，和列表页的位置一致。
        case toolbar
        /// 分栏时新建只在列表栏。
        case hidden
    }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if hasTwoRows {
                twoRows
            } else {
                singleRow
            }
        }
        .font(.title3)
        .foregroundStyle(.primary)
        .horizontalPadding(beside: verticalEdge, otherwise: alignsWithSystemBar ? 20 : 16)
        .padding(.top, 8)
        // 用负边距伸进安全区。如果改用 ignoresSafeArea，正文会把安全区再让一次，和这条栏之间空出一截。
        .padding(.bottom, alignsWithSystemBar && !editor.isKeyboardOnScreen ? bottomEdge - bottomSafeArea : 8)
        // 弹窗挂在整条栏上。编辑态的键会随键盘收起而消失，如果挂在键上，弹窗会一起关闭。
        .sheet(isPresented: $isEditingCurrencies) {
            NavigationStack {
                KeyboardCurrencyPicker()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark") { isEditingCurrencies = false }
                        }
                    }
            }
        }
    }

    /// 和旁边系统栏里的按钮排在同一行。
    private var alignsWithSystemBar: Bool { newBillPlacement != .bar }

    /// 实测系统底栏的按钮，iPhone Duo 高 48pt、离下沿 24pt；iPad 高 44pt、贴着安全区，窗口和全屏的安全区不同。
    /// 这条栏高 48pt，按中线对齐。
    private var bottomEdge: CGFloat { UIDevice.isPad ? bottomSafeArea - 2 : 24 }

    /// iPad 分栏时放得下合计和两层按键，不用换层。
    private var hasTwoRows: Bool { UIDevice.isPad && newBillPlacement == .hidden }

    private var twoRows: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                totalGroup
                if editor.isEditing {
                    filledStrip { currencyKeys }
                        .barGroup("currencies", in: glass)
                    editCurrenciesKey
                        .frame(width: height)
                        .barGroup("editCurrencies", in: glass)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .frame(height: height)
            if editor.isEditing {
                HStack(spacing: 8) {
                    convertKey
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 4)
                        .barGroup("convert", in: glass)
                    filledStrip { symbolKeys }
                        .barGroup("strip", in: glass)
                    sumKey
                        .padding(.horizontal, 4)
                        .barGroup("trailing", in: glass)
                }
                .frame(height: height)
            }
        }
    }

    /// 放得下时按键平分整行，放不下时横向滚动。
    private func filledStrip(@ViewBuilder keys: () -> some View) -> some View {
        let keys = keys()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { keys }
                .padding(.horizontal, 4)
            scrollingStrip { keys }
        }
        .frame(maxWidth: .infinity)
    }

    private var singleRow: some View {
        HStack(spacing: 8) {
            if editor.isEditing {
                conversionKeys
                    .padding(.horizontal, 4)
                    .barGroup("leading", in: glass)
                symbolStrip
                    .barGroup("strip", in: glass)
                trailingKey
                    .frame(width: height)
                    .barGroup("trailing", in: glass)
                // 竖栏只剩键盘上方一小段，完成键会被收进溢出菜单。
                if verticalEdge != nil {
                    key(systemImage: "checkmark", label: "Done", action: editor.endEditing)
                        .frame(width: height, height: height)
                        .foregroundStyle(.white)
                        .glassEffect(.regular.tint(.accentColor).interactive(), in: .circle)
                        .glassEffectID("done", in: glass)
                        .transition(.barContent)
                }
            } else {
                totalGroup
                Spacer(minLength: 0)
                if newBillPlacement == .bar {
                    key(systemImage: "square.and.pencil", label: "New Bill") { model.newBill() }
                        .frame(width: height)
                        .barGroup("trailing", in: glass)
                }
            }
        }
        .frame(height: height)
    }

    private var totalGroup: some View {
        BillTotalMenu(total: document.evaluation.total, isIssueHeld: editor.totalIssueHeld)
            .padding(.horizontal, 16)
            .barGroup("leading", in: glass, interactive: document.evaluation.total.fileTotal != nil)
    }

    private var conversionKeys: some View {
        HStack(spacing: 0) {
            key(systemImage: showsCurrencies ? "dollarsign.circle.fill" : "dollarsign.circle", label: "Currency") {
                showsCurrencies.toggle()
            }
            .accessibilityAddTraits(showsCurrencies ? .isSelected : [])
            convertKey
        }
    }

    private var convertKey: some View {
        key("in") { editor.insert("in", spaced: true) }
            .accessibilityLabel("Convert")
    }

    private var symbolStrip: some View {
        scrollingStrip {
            if showsCurrencies { currencyKeys } else { symbolKeys }
        }
        // 换层时回到开头。
        .id(showsCurrencies)
    }

    private func scrollingStrip(@ViewBuilder keys: () -> some View) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0, content: keys)
                // 末尾留出渐隐的宽度，滑到底时最后一个键完整可见。
                .padding(.leading, 4)
                .padding(.trailing, 28)
        }
        .scrollIndicators(.hidden)
        .mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                startPoint: .leading, endPoint: .trailing)
        }
    }

    private var currencies: [String] {
        KeyboardCurrencies.codes(keyboardCurrencies).filter { document.rates.rates[$0] != nil }
    }

    /// 币种层用不到 sum，所以这个位置换成编辑币种的键。它在滚动区域外，币种再多也一直可见。
    @ViewBuilder private var trailingKey: some View {
        if showsCurrencies { editCurrenciesKey } else { sumKey }
    }

    private var editCurrenciesKey: some View {
        key(systemImage: "slider.horizontal.3", label: "Edit Toolbar Currencies") {
            isEditingCurrencies = true
        }
    }

    private var sumKey: some View {
        key(systemImage: "sum", label: "Sum") { editor.insert("sum", spaced: false) }
            .accessibilityHint("Inserts sum to total the lines above.")
    }

    @ViewBuilder private var currencyKeys: some View {
        ForEach(currencies, id: \.self) { code in
            let mark = Calculator.keyboardMark(ofCurrency: code)
            key(mark.text) {
                // 只有代码要和数字隔一个空格。
                editor.insert(mark.text, spaced: mark.text == code)
                showsCurrencies = false
            }
            .accessibilityLabel(Text(verbatim: locale.localizedString(forCurrencyCode: code) ?? code))
        }
    }

    @ViewBuilder private var symbolKeys: some View {
        ForEach(["+", "−", "×", "÷", "="], id: \.self) { symbol in
            key(symbol) { editor.insert(symbol, spaced: true) }
        }
        key("%") { editor.insert("%", spaced: false) }
        key("( )", action: editor.insertParentheses)
            .accessibilityLabel("Parentheses")
        key("#", action: editor.insertHeader)
            .accessibilityLabel("Header")
        key("//") { editor.insert("//", spaced: true) }
            .accessibilityLabel("Comment")
        key("^") { editor.insert("^", spaced: true) }
    }

    private func key(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label)
                .lineLimit(1)
                .padding(.horizontal, 8)
                // 两行按键栏里的键平分整行；滚动时和单行时按内容取宽。
                .frame(minWidth: 44, maxWidth: hasTwoRows ? .infinity : nil, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func key(systemImage: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

extension View {
    /// 两种状态里同一位置的玻璃共用 ID，变形时形状连续。
    fileprivate func barGroup(_ id: String, in namespace: Namespace.ID, interactive: Bool = true) -> some View {
        frame(maxHeight: .infinity)
            .clipShape(.capsule)
            .glassEffect(.regular.interactive(interactive), in: .capsule)
            .glassEffectID(id, in: namespace)
            .transition(.barContent)
    }
}

extension Animation {
    /// iPhone 录屏实测键盘起落 83ms 走一半、180ms 走九成，和这条无回弹弹簧一致。
    static let keyboardSpring = Animation.spring(duration: 0.27, bounce: 0)
}

extension AnyTransition {
    /// 旧内容淡出后新内容才淡入，同一位置不会两层重影。
    fileprivate static let barContent = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.12).delay(0.1)),
        removal: .opacity.animation(.easeIn(duration: 0.08)))
}

/// 有合计时点开可以复制。
struct BillTotalMenu: View {
    @Environment(LibraryModel.self) private var model
    let total: BillTotal
    let isIssueHeld: Bool

    var body: some View {
        let label = TotalLabel(total: total, isIssueHeld: isIssueHeld)
        if let total = total.fileTotal {
            Menu {
                Button("Copy Total \(total.formatted(precision: model.precision))", systemImage: "doc.on.doc") {
                    model.copy(total.result(precision: model.precision))
                }
            } label: {
                label
            }
        } else {
            label
        }
    }
}

private struct TotalLabel: View {
    @Environment(LibraryModel.self) private var model
    let total: BillTotal
    /// 合计错误随行内提示一起延迟，规则见 `HintDelay`。
    let isIssueHeld: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // 辅助功能字号下「合计」和金额并排放不下，改成上下两行。
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout =
            isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text("Total")
                .foregroundStyle(.secondary)
            switch total {
            case .value(let total):
                Text(total.formatted(precision: model.precision))
                    .monospacedDigit()
                    .fontWeight(.semibold)
                    .truncationMode(.middle)
            case .cannotCalculate where !isIssueHeld:
                Text(LineIssue.cannotCalculate.hint)
                    .foregroundStyle(.secondary)
            case .cannotCalculate, .empty:
                EmptyView()
            }
        }
        .font(.body)
        .lineLimit(1)
        // 金额很长时缩小字号，不挤掉右边的新建按钮。
        .minimumScaleFactor(isStacked ? 0.35 : 0.6)
        .accessibilityElement(children: .combine)
    }
}
