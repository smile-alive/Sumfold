import SumfoldEngine
import SumfoldLibrary
import SwiftUI
import UIKit

struct EditorView: UIViewRepresentable {
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultPoints
    let document: BillDocument
    let controller: EditorController
    let takesFocus: Bool
    let onError: (any Error) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(document: document, controller: controller, onError: onError)
    }

    func makeUIView(context: Context) -> EditorTextView {
        let coordinator = context.coordinator
        let textView = EditorTextView()
        textView.baseFontSize = fontSize
        textView.interfaceLocale = context.environment.locale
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
        coordinator.textView = textView
        controller.textView = textView
        coordinator.observeUndo(of: textView)
        coordinator.observeKeyboardHide()
        textView.load(document.text, evaluation: document.evaluation)
        coordinator.reloadCount = document.reloadCount
        coordinator.shown = document.evaluation
        return textView
    }

    func updateUIView(_ textView: EditorTextView, context: Context) {
        let coordinator = context.coordinator
        textView.baseFontSize = fontSize
        textView.interfaceLocale = context.environment.locale
        if document.reloadCount != coordinator.reloadCount {
            coordinator.reloadCount = document.reloadCount
            textView.load(document.text, evaluation: document.evaluation)
        } else if document.evaluation != coordinator.shown {
            // 只更新结果，避免重新加载文本清空撤销历史。
            textView.show(document.evaluation)
        }
        coordinator.shown = document.evaluation
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let document: BillDocument
        let controller: EditorController
        let onError: (any Error) -> Void
        var reloadCount = 0
        var shown: Evaluation?
        weak var textView: EditorTextView?
        /// 令牌释放时自动取消监听，随 Coordinator 一起走。
        private var observations: [NotificationCenter.ObservationToken] = []

        init(document: BillDocument, controller: EditorController, onError: @escaping (any Error) -> Void) {
            self.document = document
            self.controller = controller
            self.onError = onError
        }

        /// TextKit 2 撤销和重做时不一定回调 textViewDidChange，需单独同步文档。
        func observeUndo(of textView: UITextView) {
            let center = NotificationCenter.default
            observations += [
                center.addObserver(of: textView.undoManager, for: UndoManager.DidUndoChangeMessage.self) {
                    [weak self] _ in self?.sync()
                },
                center.addObserver(of: textView.undoManager, for: UndoManager.DidRedoChangeMessage.self) {
                    [weak self] _ in self?.sync()
                },
            ]
        }

        /// 查找栏关闭时没有回调，键盘收起就算结束。等键盘落定再显示底栏，否则底栏会跟着键盘往下掉。
        func observeKeyboardHide() {
            observations.append(
                NotificationCenter.default.addObserver(of: nil, for: UIResponder.KeyboardDidHideMessage.self) {
                    [weak self] _ in self?.controller.setFinding(false)
                })
        }

        func textViewDidChange(_ textView: UITextView) {
            sync()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            self.textView?.selectionDidChange()
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            // 查找时点进正文，系统会关掉查找栏。
            controller.setFinding(false)
            setEditing(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            setEditing(false)
        }

        /// 完成按钮和底栏都读这个状态，放进动画后才会随键盘一起变形。
        private func setEditing(_ isEditing: Bool) {
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .keyboardSpring) {
                controller.isEditing = isEditing
            }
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

final class EditorTextView: UITextView {
    private static let gutter: CGFloat = 12
    private static let sideInset: CGFloat = 16

    private var regularFont: UIFont
    private var boldFont: UIFont
    private var plainAttributes: [NSAttributedString.Key: Any]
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

    var baseFontSize = EditorFontSize.defaultPoints {
        didSet {
            if baseFontSize != oldValue { updateFonts() }
        }
    }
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

    private static func fonts(
        for traits: UITraitCollection?, baseSize: Int
    ) -> (
        regular: UIFont, bold: UIFont, plain: [NSAttributedString.Key: Any]
    ) {
        // 不用 Menlo：它的 `$` 比字母细。
        let base = UIFont.monospacedSystemFont(ofSize: CGFloat(EditorFontSize.clamped(baseSize)), weight: .regular)
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: base, compatibleWith: traits)
        let bold = font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? font
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = (font.pointSize * 0.35).rounded()
        return (font, bold, [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph])
    }

    init() {
        (regularFont, boldFont, plainAttributes) = Self.fonts(for: nil, baseSize: EditorFontSize.defaultPoints)
        resultsView = ResultsView(font: regularFont, boldFont: boldFont)
        super.init(frame: .zero, textContainer: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.updateFonts()
        }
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

    override var keyCommands: [UIKeyCommand]? {
        let base = super.keyCommands ?? []
        return base + [
            UIKeyCommand(input: "+", modifierFlags: .command, action: #selector(increaseFontSize)),
            UIKeyCommand(input: "=", modifierFlags: .command, action: #selector(increaseFontSize)),
            UIKeyCommand(input: "-", modifierFlags: .command, action: #selector(decreaseFontSize)),
            UIKeyCommand(input: "0", modifierFlags: .command, action: #selector(resetFontSize)),
        ]
    }

    @objc private func increaseFontSize() {
        UserDefaults.standard.set(EditorFontSize.increased(from: baseFontSize), forKey: EditorFontSize.storageKey)
    }

    @objc private func decreaseFontSize() {
        UserDefaults.standard.set(EditorFontSize.decreased(from: baseFontSize), forKey: EditorFontSize.storageKey)
    }

    @objc private func resetFontSize() {
        UserDefaults.standard.set(EditorFontSize.defaultPoints, forKey: EditorFontSize.storageKey)
    }

    private func updateFonts() {
        (regularFont, boldFont, plainAttributes) = Self.fonts(for: traitCollection, baseSize: baseFontSize)
        resultsView.setFonts(regular: regularFont, bold: boldFont)
        typingAttributes = plainAttributes
        // 语法颜色是渲染属性，不在文本存储里，整段重设字体不会丢。标题加粗随后由 boldHeaders 补回。
        textStorage.setAttributes(plainAttributes, range: NSRange(location: 0, length: textStorage.length))
        boldHeaders()
        lineElements = nil
        setNeedsLayout()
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
        lineElements = nil
        if !isFirstResponder { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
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

    var interfaceLocale = Locale.autoupdatingCurrent {
        didSet {
            if interfaceLocale != oldValue { decorateViewport() }
        }
    }

    private var resultsWidth: CGFloat {
        min(max(bounds.width * 0.38, 110), 240)
    }

    override func layoutSubviews() {
        let insets = UIEdgeInsets(
            top: 12, left: Self.sideInset, bottom: 24, right: Self.sideInset + resultsWidth + Self.gutter)
        if textContainerInset != insets { textContainerInset = insets }
        super.layoutSubviews()
    }

    /// 滚动也会走到这里。不能放在 layoutSubviews 里：那时视口范围可能还是旧的，字号变小后新露出的行会没有结果。
    override func textViewportLayoutControllerDidLayout(_ textViewportLayoutController: NSTextViewportLayoutController)
    {
        super.textViewportLayoutControllerDidLayout(textViewportLayoutController)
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

    // MARK: Accessibility

    // 结果是画上去的，文本视图本身读不到。不在编辑时逐行读「原文，结果」；
    // 编辑时交回文本视图，光标行的结果另有播报。
    override var isAccessibilityElement: Bool {
        get { isFirstResponder }
        set {}
    }

    // 系统不持有这些元素，每次现建会被立即释放，所以缓存，内容或宽度变了再重建。
    private var lineElements: (width: CGFloat, elements: [Any])?

    override var accessibilityElements: [Any]? {
        get {
            guard !isFirstResponder else { return nil }
            if let lineElements, lineElements.width == bounds.width { return lineElements.elements }
            let elements = lineAccessibilityElements()
            lineElements = (bounds.width, elements)
            return elements
        }
        set {}
    }

    // 重写不会继承 UIKit 上的 @discardableResult，调用处多数不关心结果。
    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { UIAccessibility.post(notification: .layoutChanged, argument: self) }
        return became
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
        return resigned
    }

    private func lineAccessibilityElements() -> [Any] {
        guard let layoutManager = textLayoutManager,
            let contentStorage = layoutManager.textContentManager as? NSTextContentStorage
        else { return [] }
        let documentStart = contentStorage.documentRange.location
        let text = textStorage.string as NSString
        var elements: [Any] = []
        layoutManager.enumerateTextLayoutFragments(from: documentStart, options: [.ensuresLayout]) { fragment in
            let range = fragment.rangeInElement
            let start = contentStorage.offset(from: documentStart, to: range.location)
            let length = contentStorage.offset(from: range.location, to: range.endLocation)
            let source = text.substring(with: NSRange(location: start, length: length))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty else { return true }
            let line = lineIndex(at: start)
            let detail = line < lines.count ? lines[line].result ?? lines[line].issue?.hint : nil
            let element = LineElement(accessibilityContainer: self)
            element.editor = self
            element.offset = start
            element.accessibilityLabel = [source, detail].compactMap { $0 }.joined(separator: ", ")
            // 宽度铺到右边，把结果列也算进这一行。
            var frame = fragment.layoutFragmentFrame.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
            frame.size.width = bounds.width - frame.minX
            element.accessibilityFrameInContainerSpace = frame
            elements.append(element)
            return true
        }
        return elements
    }

    private final class LineElement: UIAccessibilityElement {
        weak var editor: EditorTextView?
        var offset = 0

        override func accessibilityActivate() -> Bool {
            guard let editor else { return false }
            editor.selectedRange = NSRange(location: offset, length: 0)
            return editor.becomeFirstResponder()
        }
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
    private var font: UIFont
    private var boldFont: UIFont

    func setFonts(regular: UIFont, bold: UIFont) {
        font = regular
        boldFont = bold
        setNeedsDisplay()
    }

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
            let scale = ResultColumn.scale(textWidth: width, columnWidth: item.width)
            context.saveGState()
            context.translateBy(x: bounds.width, y: item.baseline)
            context.scaleBy(x: scale, y: scale)
            string.draw(at: CGPoint(x: -width, y: -font.ascender))
            context.restoreGState()
        }
    }

    /// 只给提示加省略号。金额放不下时整体缩小，截掉任何一位都会变成另一个数。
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
