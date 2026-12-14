import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UIKit

struct EditorView: UIViewRepresentable {
    let document: BillDocument
    let controller: EditorController
    let takesFocus: Bool
    let displayCurrency: String
    let onError: (any Error) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(document: document, controller: controller, onError: onError)
    }

    func makeUIView(context: Context) -> EditorTextView {
        let coordinator = context.coordinator
        let textView = EditorTextView()
        textView.delegate = coordinator
        textView.takesFocusWhenShown = takesFocus
        textView.formatter = { [document] text in
            // 组字等情况下文本可能尚未同步，此时让整理自己计算。
            let evaluation = text.utf16.elementsEqual(document.text.utf16) ? document.evaluation : nil
            return BillFormatter.format(
                text, line: nil, precision: document.precision, rates: document.rates, evaluation: evaluation)
        }
        textView.onCursorLineResultChange = { [controller] in controller.cursorLineResult = $0 }
        textView.onTotalIssueHeldChange = { [controller] in controller.totalIssueHeld = $0 }
        let keyboardBar = UIHostingController(rootView: keyboardBar(for: textView))
        keyboardBar.view.backgroundColor = .clear
        // 按动态字体放大高度，按键文字变大时不被截断。
        keyboardBar.view.frame.size.height = UIFontMetrics(forTextStyle: .title3).scaledValue(for: 60)
        textView.inputAccessoryView = keyboardBar.view
        coordinator.keyboardBar = keyboardBar
        coordinator.textView = textView
        controller.textView = textView
        coordinator.observeUndo(of: textView)
        textView.load(document.text, evaluation: document.evaluation)
        coordinator.reloadCount = document.reloadCount
        coordinator.shown = document.evaluation
        return textView
    }

    func updateUIView(_ textView: EditorTextView, context: Context) {
        let coordinator = context.coordinator
        if let keyboardBar = coordinator.keyboardBar, keyboardBar.rootView.currencies != currencies() {
            keyboardBar.rootView = self.keyboardBar(for: textView)
        }
        if document.reloadCount != coordinator.reloadCount {
            coordinator.reloadCount = document.reloadCount
            textView.load(document.text, evaluation: document.evaluation)
        } else if document.evaluation != coordinator.shown {
            // 只更新结果，避免重新加载文本清空撤销历史。
            textView.show(document.evaluation)
        }
        coordinator.shown = document.evaluation
    }

    /// 文本视图持有键盘栏，键盘栏只能弱引用它。
    private func keyboardBar(for textView: EditorTextView) -> KeyboardBar {
        KeyboardBar(
            currencies: currencies(),
            insert: { [weak textView] token, spaced in textView?.insert(token, spaced: spaced) },
            header: { [weak textView] in textView?.insertHeader() },
            parentheses: { [weak textView] in textView?.insertParentheses() })
    }

    @AppStorage(KeyboardCurrencies.key) private var keyboardCurrencies = KeyboardCurrencies.defaultValue

    /// 显示币种没勾选时补在最前面。
    private func currencies() -> [String] {
        let codes = KeyboardCurrencies.codes(keyboardCurrencies)
        return (codes.contains(displayCurrency) ? codes : [displayCurrency] + codes)
            .filter { document.rates.rates[$0] != nil }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let document: BillDocument
        let controller: EditorController
        let onError: (any Error) -> Void
        var reloadCount = 0
        var shown: Evaluation?
        var keyboardBar: UIHostingController<KeyboardBar>?
        weak var textView: EditorTextView?

        init(document: BillDocument, controller: EditorController, onError: @escaping (any Error) -> Void) {
            self.document = document
            self.controller = controller
            self.onError = onError
        }

        /// TextKit 2 撤销和重做时不一定回调 textViewDidChange，需单独同步文档。
        func observeUndo(of textView: UITextView) {
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(undoManagerDidChange), name: name, object: textView.undoManager)
            }
        }

        @objc private func undoManagerDidChange(_ notification: Notification) {
            sync()
        }

        func textViewDidChange(_ textView: UITextView) {
            sync()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            self.textView?.selectionDidChange()
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            controller.isEditing = true
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            controller.isEditing = false
        }

        /// 插入前统一换行和空格，让文本存储与计算使用相同的偏移。
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            let normalized = BillText.editorText(text)
            guard normalized != text else { return true }
            guard let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
                let end = textView.position(from: start, offset: range.length),
                let textRange = textView.textRange(from: start, to: end)
            else { return false }
            textView.replace(textRange, withText: normalized)
            return false
        }

        private func sync() {
            guard let textView else { return }
            // 修改文本属性会打断输入法组字，等提交后再同步。
            guard textView.markedTextRange == nil else {
                textView.compositionDidChange()
                return
            }
            document.edit(textView.textStorage.string, onError: onError)
            textView.show(document.evaluation, afterEdit: true)
            shown = document.evaluation
        }
    }
}

/// 中文键盘要切到符号层才能打出这些符号，所以放进键盘栏。
struct KeyboardBar: View {
    let currencies: [String]
    let insert: (_ token: String, _ spaced: Bool) -> Void
    let header: () -> Void
    let parentheses: () -> Void
    /// 币种在栏内换层，不用系统菜单：菜单从键盘栏弹出时，iPhone 镜像里位置会错。
    @State private var showsCurrencies = false

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    key(
                        systemImage: showsCurrencies ? "dollarsign.circle.fill" : "dollarsign.circle", label: "Currency"
                    ) {
                        showsCurrencies.toggle()
                    }
                    .accessibilityAddTraits(showsCurrencies ? .isSelected : [])
                    key("in") { insert("in", true) }
                        .accessibilityLabel("Convert")
                }
                .padding(.horizontal, 4)
                .barGroup()
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        if showsCurrencies { currencyKeys } else { symbolKeys }
                    }
                    // 末尾留出渐隐的宽度，滑到底时最后一个键完整可见。
                    .padding(.leading, 4)
                    .padding(.trailing, 28)
                }
                // 换层时回到开头。
                .id(showsCurrencies)
                .scrollIndicators(.hidden)
                .mask {
                    LinearGradient(
                        stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                        startPoint: .leading, endPoint: .trailing)
                }
                .barGroup()
                key(systemImage: "sum", label: "Sum") { insert("sum", false) }
                    .accessibilityHint("Inserts sum, which adds up the lines above.")
                    .padding(.horizontal, 4)
                    .barGroup()
            }
        }
        .font(.title3)
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var currencyKeys: some View {
        ForEach(currencies, id: \.self) { code in
            let mark = Calculator.keyboardMark(ofCurrency: code)
            // 只有代码要和数字隔一个空格。
            key(mark.text) { pick(mark.text, spaced: mark.text == code) }
                .accessibilityLabel(Text(verbatim: Locale.current.localizedString(forCurrencyCode: code) ?? code))
        }
    }

    private func pick(_ currency: String, spaced: Bool) {
        insert(currency, spaced)
        showsCurrencies = false
    }

    @ViewBuilder private var symbolKeys: some View {
        ForEach(["+", "−", "×", "÷", "="], id: \.self) { symbol in
            key(symbol) { insert(symbol, true) }
        }
        key("%") { insert("%", false) }
        key("( )", action: parentheses)
            .accessibilityLabel("Parentheses")
        key("#", action: header)
            .accessibilityLabel("Header")
        key("//") { insert("//", true) }
            .accessibilityLabel("Comment")
        key("^") { insert("^", true) }
    }

    private func key(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 44)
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
    fileprivate func barGroup() -> some View {
        clipShape(.capsule)
            .glassEffect(.regular.interactive(), in: .capsule)
            // 玻璃按背后内容的明暗切换深浅。键盘弹出途中背后还没有页面内容，会先变深再变浅。
            // 垫一层页面底色，深浅只跟系统外观走。
            .background(Color(.systemBackground), in: .capsule)
    }
}

final class EditorTextView: UITextView {
    private static let gutter: CGFloat = 12
    private static let sideInset: CGFloat = 16

    private let regularFont: UIFont
    private let boldFont: UIFont
    private let plainAttributes: [NSAttributedString.Key: Any]
    private let resultsView: ResultsView
    private var lines: [LineEvaluation] = []
    private var lineStarts = LineStarts("")
    // 计算时的行首偏移。组字期间，编辑器里的行首位置可能已经改变。
    private var evaluatedLineStarts = LineStarts("")
    private var heldHintLine: Int?
    private var releaseHintTask: Task<Void, Never>?
    private var totalCannotCalculate = false
    private var cursorLineResult: String?
    private var lastSpoken: String?

    var takesFocusWhenShown = false
    /// 由 `EditorView` 提供，使用文档当前的精度和汇率校验整理结果。
    var formatter: ((String) -> String)?
    var onCursorLineResultChange: ((String?) -> Void)?
    var onTotalIssueHeldChange: ((Bool) -> Void)?

    // updateUIView 里也会走到这里，SwiftUI 更新视图期间不能改状态，所以延后通知。
    private var totalIssueHeld = false {
        didSet {
            guard totalIssueHeld != oldValue else { return }
            Task { [weak self] in
                guard let self else { return }
                onTotalIssueHeldChange?(totalIssueHeld)
            }
        }
    }

    init() {
        // 不用 Menlo：它的 `$` 比字母细。
        let base = UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)
        // 字号只在打开账单时跟随动态字体，阅读中途改系统字号要重新打开账单才生效。
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
        let bold = font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? font
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = (font.pointSize * 0.35).rounded()
        regularFont = font
        boldFont = bold
        plainAttributes = [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
        resultsView = ResultsView(font: font, boldFont: bold)
        super.init(frame: .zero, textContainer: nil)
        // 访问 layoutManager 会让 UITextView 永久退回 TextKit 1。
        precondition(textLayoutManager != nil, "the editor relies on TextKit 2")

        autocorrectionType = .no
        // 变量名区分大小写，自动大写会让行首的 rent 变成 Rent。
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        inlinePredictionType = .no
        mathExpressionCompletionType = .no
        writingToolsBehavior = .none
        dataDetectorTypes = []
        isFindInteractionEnabled = true
        keyboardDismissMode = .interactive
        alwaysBounceVertical = true
        backgroundColor = .systemBackground
        typingAttributes = plainAttributes
        addSubview(resultsView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard takesFocusWhenShown, window != nil else { return }
        takesFocusWhenShown = false
        // 推入动画途中弹键盘，按键栏会和键盘脱节。等推入结束再弹，两者一起升起。
        let controller = sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController }
        guard let transition = (controller as? UIViewController)?.transitionCoordinator else {
            becomeFirstResponder()
            return
        }
        transition.animate(alongsideTransition: nil) { [weak self] context in
            if !context.isCancelled { self?.becomeFirstResponder() }
        }
    }

    func load(_ text: String, evaluation: Evaluation) {
        let selection = selectedRange
        textStorage.setAttributedString(NSAttributedString(string: text, attributes: plainAttributes))
        undoManager?.removeAllActions()
        selectedRange = NSRange(location: min(selection.location, textStorage.length), length: 0)
        show(evaluation)
    }

    func show(_ evaluation: Evaluation, afterEdit: Bool = false) {
        // 组字期间，计算结果的偏移与文本存储不一致。
        guard markedTextRange == nil else {
            compositionDidChange()
            return
        }
        let before = lines
        lines = evaluation.lines
        lineStarts = LineStarts(textStorage.string)
        evaluatedLineStarts = lineStarts
        let cursorLine = lineIndex(at: selectedRange.location)
        let totalIssueWasShown = totalCannotCalculate && !totalIssueHeld
        totalCannotCalculate = evaluation.total == .cannotCalculate
        holdHint(
            afterEdit
                ? HintDelay.heldLine(
                    afterEditOn: cursorLine, hasIssue: cursorLine < lines.count && lines[cursorLine].issue != nil,
                    wasShown: cursorLine < before.count && before[cursorLine].issue != nil
                        && heldHintLine != cursorLine)
                : nil)
        totalIssueHeld = HintDelay.holdsTotalIssue(
            heldLine: heldHintLine, cannotCalculate: totalCannotCalculate, wasShown: totalIssueWasShown)
        boldHeaders()
        decorateViewport()
        updateCursorLineResult(announce: afterEdit)
    }

    func compositionDidChange() {
        lineStarts = LineStarts(textStorage.string)
        decorateViewport()
    }

    func selectionDidChange() {
        updateCursorLineResult(announce: false)
        guard heldHintLine != nil else { return }
        // 选区通知可能早于行首偏移更新，下一轮再判断是否换行。
        Task { [weak self] in
            guard let self,
                HintDelay.heldLine(heldHintLine, afterCursorMovedTo: lineIndex(at: selectedRange.location)) == nil
            else { return }
            releaseHeldHint()
        }
    }

    private func holdHint(_ line: Int?) {
        releaseHintTask?.cancel()
        heldHintLine = line
        guard line != nil else { return }
        releaseHintTask = Task { [weak self] in
            try? await Task.sleep(for: HintDelay.interval)
            guard !Task.isCancelled else { return }
            self?.releaseHeldHint()
        }
    }

    private func releaseHeldHint() {
        guard heldHintLine != nil else { return }
        heldHintLine = nil
        totalIssueHeld = false
        decorateViewport()
        updateCursorLineResult(announce: true)
    }

    /// 自绘结果不在无障碍树里。编辑时播报光标所在行的结果，避免盖过打字回显。
    /// 不编辑时 VoiceOver 读不到每行结果，只能读到底部的合计。若要逐行浏览，需为结果列提供无障碍元素。
    private func updateCursorLineResult(announce: Bool) {
        let line = lineIndex(at: selectedRange.location)
        let result = line < lines.count ? lines[line].result : nil
        if result != cursorLineResult {
            cursorLineResult = result
            // 同样可能发生在 SwiftUI 更新视图期间。
            Task { [weak self] in self?.onCursorLineResultChange?(result) }
        }
        let spoken = result ?? (line < lines.count && line != heldHintLine ? lines[line].issue?.hint : nil)
        defer { lastSpoken = spoken }
        if announce, isFirstResponder, let spoken, spoken != lastSpoken, UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: spoken)
        }
    }

    private func lineIndex(at offset: Int) -> Int {
        lineStarts.line(at: offset)
    }

    // MARK: Keyboard bar

    /// 运算符前后补空格，行首或已有空白时不重复。
    func insert(_ token: String, spaced: Bool) {
        let string = textStorage.string as NSString
        let location = selectedRange.location
        let previous = location > 0 ? string.character(at: location - 1) : nil
        let needsLeadingSpace = spaced && previous != nil && previous != 0x20 && previous != 0x0A
        insertText((needsLeadingSpace ? " " : "") + token + (spaced ? " " : ""))
    }

    func insertHeader() {
        let string = textStorage.string as NSString
        let selection = selectedRange
        let lineStart = string.lineRange(for: NSRange(location: selection.location, length: 0)).location
        guard !string.substring(from: lineStart).drop(while: { $0 == " " }).hasPrefix("#"),
            let start = position(from: beginningOfDocument, offset: lineStart),
            let range = textRange(from: start, to: start)
        else { return }
        replace(range, withText: "# ")
        selectedRange = NSRange(location: selection.location + 2, length: selection.length)
    }

    /// 光标在非空括号的 `)` 前时跳出括号，否则插入 `()` 或括起选中文字。
    func insertParentheses() {
        let string = textStorage.string as NSString
        let range = selectedRange
        if range.length == 0, range.location > 0, range.location < string.length,
            string.character(at: range.location) == 0x29, string.character(at: range.location - 1) != 0x28
        {
            selectedRange = NSRange(location: range.location + 1, length: 0)
            return
        }
        let selected = string.substring(with: range)
        insertText("(" + selected + ")")
        if selected.isEmpty { selectedRange = NSRange(location: selectedRange.location - 1, length: 0) }
    }

    // MARK: Layout

    private var resultsWidth: CGFloat {
        min(max(bounds.width * 0.38, 110), 240)
    }

    override func layoutSubviews() {
        let insets = UIEdgeInsets(
            top: 12, left: Self.sideInset, bottom: 24, right: Self.sideInset + resultsWidth + Self.gutter)
        if textContainerInset != insets { textContainerInset = insets }
        super.layoutSubviews()
        // 滚动也会走到这里，借此刷新可见区域的结果和高亮。
        decorateViewport()
    }

    /// 折行时，结果对齐首行基线。
    private func decorateViewport() {
        guard let layoutManager = textLayoutManager,
            let contentStorage = layoutManager.textContentManager as? NSTextContentStorage,
            let viewport = layoutManager.textViewportLayoutController.viewportRange
        else {
            resultsView.items = []
            return
        }
        let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
        let right = bounds.width - Self.sideInset
        let documentStart = contentStorage.documentRange.location
        var items: [ResultsView.Item] = []
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        layoutManager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else {
                return false
            }
            colorSyntax(in: fragment, layoutManager: layoutManager, contentStorage: contentStorage)
            let frame = fragment.layoutFragmentFrame
            top = min(top, origin.y + frame.minY)
            bottom = max(bottom, origin.y + frame.maxY)
            let line = lineIndex(at: contentStorage.offset(from: documentStart, to: fragment.rangeInElement.location))
            guard line < lines.count, let first = fragment.textLineFragments.first else { return true }
            let baseline = origin.y + frame.minY + first.typographicBounds.minY + first.glyphOrigin.y
            if let result = lines[line].result {
                items.append(
                    ResultsView.Item(
                        text: result, isBold: lines[line].isAggregate, isHint: false, width: resultsWidth,
                        baseline: baseline))
            } else if let issue = lines[line].issue, line != heldHintLine {
                let lineEnd = origin.x + frame.minX + first.typographicBounds.maxX
                let width = ResultColumn.hintWidth(
                    right: right, lineEnd: lineEnd, gap: Self.gutter, minimum: resultsWidth)
                items.append(
                    ResultsView.Item(text: issue.hint, isBold: false, isHint: true, width: width, baseline: baseline))
            }
            return true
        }
        guard top < bottom else {
            resultsView.items = []
            return
        }
        resultsView.frame = CGRect(x: Self.sideInset, y: top, width: right - Self.sideInset, height: bottom - top)
        resultsView.items = items.map { item in
            var item = item
            item.baseline -= top
            return item
        }
    }

    // MARK: Syntax

    /// 渲染属性不触发布局，重新上色时滚动位置保持不变。
    private func colorSyntax(
        in fragment: NSTextLayoutFragment, layoutManager: NSTextLayoutManager, contentStorage: NSTextContentStorage
    ) {
        let documentStart = contentStorage.documentRange.location
        let paragraph = fragment.rangeInElement
        let start = contentStorage.offset(from: documentStart, to: paragraph.location)
        let length = contentStorage.offset(from: paragraph.location, to: paragraph.endLocation)
        if markedTextRange != nil { return }
        let line = lineIndex(at: start)
        layoutManager.setRenderingAttributes([:], for: paragraph)
        guard line < lines.count, line < evaluatedLineStarts.count else { return }
        let evaluatedStart = evaluatedLineStarts[line]
        for span in lines[line].spans where span.range.upperBound - evaluatedStart <= length {
            guard
                let lower = contentStorage.location(
                    paragraph.location, offsetBy: span.range.lowerBound - evaluatedStart),
                let upper = contentStorage.location(lower, offsetBy: span.range.count),
                let range = NSTextRange(location: lower, end: upper)
            else { continue }
            layoutManager.setRenderingAttributes([.foregroundColor: SyntaxColor.color(for: span.category)], for: range)
        }
    }

    // 字重影响布局，必须写入文本存储。
    private func boldHeaders() {
        var headers = IndexSet()
        let length = textStorage.length
        for line in lines {
            for span in line.spans where span.category == .header {
                headers.insert(integersIn: span.range.clamped(to: 0..<length))
            }
        }
        var bold = IndexSet()
        textStorage.enumerateAttribute(.font, in: NSRange(location: 0, length: length)) { value, range, _ in
            if (value as? UIFont) == boldFont {
                bold.insert(integersIn: range.location..<NSMaxRange(range))
            }
        }
        let toBold = headers.subtracting(bold)
        let toRegular = bold.subtracting(headers)
        guard !toBold.isEmpty || !toRegular.isEmpty else { return }
        textStorage.beginEditing()
        for range in toBold.rangeView {
            textStorage.addAttribute(.font, value: boldFont, range: NSRange(range))
        }
        for range in toRegular.rangeView {
            textStorage.addAttribute(.font, value: regularFont, range: NSRange(range))
        }
        textStorage.endEditing()
    }

    // MARK: Formatting

    /// 只替换有变化的一段，撤销一步即可恢复。组字期间不整理，避免打断输入法。
    func applyFormatting() {
        guard markedTextRange == nil, let formatter else { return }
        let text = textStorage.string
        guard let edit = TextReplacement(from: Array(text.utf16), to: Array(formatter(text).utf16)),
            let from = position(from: beginningOfDocument, offset: edit.range.lowerBound),
            let to = position(from: from, offset: edit.range.count),
            let range = textRange(from: from, to: to)
        else { return }
        let selection = selectedRange
        let start = edit.map(selection.location)
        let end = edit.map(NSMaxRange(selection))
        replace(range, withText: String(decoding: edit.replacement, as: UTF16.self))
        selectedRange = NSRange(location: start, length: max(end - start, 0))
    }
}

final class ResultsView: UIView {
    struct Item {
        var text: String
        var isBold: Bool
        var isHint: Bool
        /// 从右边缘向左计算。
        var width: CGFloat
        var baseline: CGFloat
    }

    var items: [Item] = [] {
        didSet { setNeedsDisplay() }
    }
    private let font: UIFont
    private let boldFont: UIFont

    init(font: UIFont, boldFont: UIFont) {
        self.font = font
        self.boldFont = boldFont
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        for item in items {
            let string = attributedText(item)
            let width = string.size().width
            let font = item.isBold ? boldFont : font
            context.saveGState()
            context.clip(to: CGRect(x: bounds.width - item.width, y: 0, width: item.width, height: bounds.height))
            string.draw(at: CGPoint(x: bounds.width - width, y: item.baseline - font.ascender))
            context.restoreGState()
        }
    }

    /// 只给提示加省略号。数字从左侧裁剪，避免截掉末位后看起来仍是完整金额。
    private func attributedText(_ item: Item) -> NSAttributedString {
        var string = NSAttributedString(string: item.text, attributes: attributes(item))
        guard item.isHint else { return string }
        var text = item.text
        while string.size().width > item.width, !text.isEmpty {
            text.removeLast()
            string = NSAttributedString(string: text + "…", attributes: attributes(item))
        }
        return string
    }

    private func attributes(_ item: Item) -> [NSAttributedString.Key: Any] {
        [
            .font: item.isBold ? boldFont : font,
            .foregroundColor: item.isHint ? UIColor.secondaryLabel : tintColor ?? .tintColor,
        ]
    }
}

/// 变量和币种在深浅背景下的对比度须达到 4.5:1，注释须达到 3:1。
enum SyntaxColor {
    static func color(for category: SyntaxCategory) -> UIColor {
        switch category {
        case .variable: .link
        case .number: .label
        case .currency: .systemIndigo
        case .comment: .secondaryLabel
        case .header: .label
        }
    }
}
