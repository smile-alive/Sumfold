import AppKit
import SumfoldCore
import SumfoldLibrary

final class EditorTextView: NSTextView {
    private static let gutter: CGFloat = 16
    static let inset: CGFloat = 12

    private static let defaultFont = editorFont(size: 13)

    var interfaceLocale = Locale.autoupdatingCurrent {
        didSet {
            if interfaceLocale != oldValue { decorateViewport() }
        }
    }

    var fontSize = EditorFontSize.defaultPoints {
        didSet { applyFontSize() }
    }
    var takesFocusWhenShown = false
    private var regularFont = defaultFont
    private var boldFont = bold(defaultFont)
    private var plainAttributes: [NSAttributedString.Key: Any] {
        [.font: regularFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.paragraph(for: regularFont)]
    }

    private let contentStorage: NSTextContentStorage
    private let resultsView = ResultsView(font: defaultFont, boldFont: bold(defaultFont))
    private var lineResults = LineResults() {
        didSet {
            guard lineResults.isTotalIssueHeld != oldValue.isTotalIssueHeld else { return }
            // 编辑时立即隐藏合计错误，避免闪烁。恢复显示可能发生在 updateNSView 中，
            // 所以等视图更新结束后再读取最新状态，以免覆盖下一次编辑。
            if lineResults.isTotalIssueHeld {
                onTotalIssueHeldChange?(true)
            } else {
                Task { [weak self] in
                    guard let self else { return }
                    onTotalIssueHeldChange?(lineResults.isTotalIssueHeld)
                }
            }
        }
    }
    var onTotalIssueHeldChange: ((Bool) -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    // 第一响应者可能在 SwiftUI 更新视图的过程中变化，等更新结束再改状态。
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { Task { [onFocusChange] in onFocusChange?(true) } }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { Task { [onFocusChange] in onFocusChange?(false) } }
        return accepted
    }

    private var releaseHintTask: Task<Void, Never>?

    init() {
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        // setFrameSize 需为结果列预留宽度。
        container.widthTracksTextView = false
        layoutManager.textContainer = container
        let storage = NSTextContentStorage()
        storage.addTextLayoutManager(layoutManager)
        contentStorage = storage
        super.init(frame: .zero, textContainer: container)
        precondition(textLayoutManager != nil, "the editor relies on TextKit 2")

        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        smartInsertDeleteEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        inlinePredictionType = .no
        // 避免 macOS 在行内重复显示计算结果。
        mathExpressionCompletionType = .no
        writingToolsBehavior = .none

        font = regularFont
        textColor = .labelColor
        backgroundColor = .textBackgroundColor
        defaultParagraphStyle = Self.paragraph(for: regularFont)
        typingAttributes = plainAttributes
        textContainerInset = NSSize(width: Self.inset, height: Self.inset)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        addSubview(resultsView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        menu.addItem(withTitle: String(appLocalized: "Cut"), action: #selector(cut(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(appLocalized: "Copy"), action: #selector(copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(appLocalized: "Paste"), action: #selector(paste(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(appLocalized: "Format Bill"), action: #selector(formatBill(_:)), keyEquivalent: "")
        return menu
    }

    func load(_ text: String, evaluation: Evaluation) {
        let selection = selectedRange()
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: plainAttributes))
        undoManager?.removeAllActions()
        let length = (text as NSString).length
        setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        show(evaluation)
    }

    func show(_ evaluation: Evaluation, afterEdit: Bool = false) {
        // 组字期间，计算结果的偏移与文本存储不一致。
        guard !hasMarkedText() else {
            compositionDidChange()
            return
        }
        let spokenBefore = cursorLineSpokenResult
        lineResults.show(evaluation, text: string, cursor: selectedRange().location, afterEdit: afterEdit)
        scheduleHintRelease()
        // 补上组字期间推迟的字号变化。
        applyFontSize()
        boldHeaders()
        // 下方的 `sum` 即使没有重新布局，也可能需要更新结果。
        decorateViewport()
        announceCursorLineResult(ifChangedFrom: spokenBefore)
    }

    private func scheduleHintRelease() {
        releaseHintTask?.cancel()
        guard lineResults.heldLine != nil else { return }
        releaseHintTask = Task { [weak self] in
            try? await Task.sleep(for: HintDelay.interval)
            guard !Task.isCancelled else { return }
            self?.releaseHeldHint()
        }
    }

    private func releaseHeldHint() {
        guard lineResults.heldLine != nil else { return }
        let spokenBefore = cursorLineSpokenResult
        lineResults.releaseHold()
        decorateViewport()
        announceCursorLineResult(ifChangedFrom: spokenBefore)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard lineResults.heldLine != nil else { return }
        // 选区通知可能早于行首偏移更新，下一轮再判断是否换行。
        Task { [weak self] in
            guard let self, lineResults.releasesHold(cursor: selectedRange().location) else { return }
            releaseHeldHint()
        }
    }

    // makeNSView 写入正文时会同步输入上下文。输入法停用旧会话时会嵌套运行 run loop，导致 SwiftUI 布局重入并崩溃。
    // 所以进入窗口前不返回输入上下文。
    override var inputContext: NSTextInputContext? {
        window == nil ? nil : super.inputContext
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard takesFocusWhenShown, let window else { return }
        takesFocusWhenShown = false
        window.makeFirstResponder(self)
    }

    // MARK: Accessibility
    override func accessibilityChildren() -> [Any]? {
        (super.accessibilityChildren() ?? []) + resultsView.resultElements
    }

    private var cursorLineSpokenResult: String? {
        let location = selectedRange().location
        return lineResults.result(at: location)
            ?? lineResults.shownIssue(onLine: lineResults.lineIndex(at: location))?.hint
    }

    /// VoiceOver 无法感知自绘结果的变化。只播报光标所在行，避免盖过打字回显。
    private func announceCursorLineResult(ifChangedFrom before: String?) {
        guard window?.firstResponder === self, let after = cursorLineSpokenResult, after != before else { return }
        // AppKit 要求将播报通知发送给应用元素。
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: after, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func compositionDidChange() {
        lineResults.textDidChange(string)
        decorateViewport()
    }

    var onCompositionChange: (() -> Void)?
    private var inputDepth = 0

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        trackingComposition {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
    }

    override func unmarkText() {
        trackingComposition { super.unmarkText() }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        trackingComposition { super.insertText(string, replacementRange: replacementRange) }
    }

    /// 这几个方法在 AppKit 内部可能互相调用，只在最外层返回后通知，免得把中间状态的文本写进文档。
    private func trackingComposition(_ input: () -> Void) {
        inputDepth += 1
        input()
        inputDepth -= 1
        if inputDepth == 0 { onCompositionChange?() }
    }

    func commitComposition() {
        guard hasMarkedText() else { return }
        unmarkText()
        // 输入法另外记着组字状态，要让它一起放弃。
        inputContext?.discardMarkedText()
    }

    // MARK: Width

    private var resultsWidth: CGFloat {
        max(min(bounds.width, ResultColumn.maxContentWidth + 2 * Self.inset) * 0.35, 120)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let inset = Self.inset + ResultColumn.sideMargin(availableWidth: newSize.width - 2 * Self.inset)
        if textContainerInset.width != inset { textContainerInset.width = inset }
        let width = max(newSize.width - 2 * textContainerInset.width - resultsWidth - Self.gutter, 40)
        if let textContainer, textContainer.size.width != width {
            textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
    }

    // MARK: Font

    /// 不用 Menlo：它的 `$` 比字母细。
    private static func editorFont(size: CGFloat) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// 用 lineSpacing 调整行距，避免 lineHeightMultiple 抬高插入点和结果基线。
    private static func paragraph(for font: NSFont) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (font.pointSize * 0.35).rounded()
        return style
    }

    private static func bold(_ font: NSFont) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
    }

    /// 直接修改字体，保留选区和撤销历史。
    private func applyFontSize() {
        let size = CGFloat(EditorFontSize.clamped(fontSize))
        // 组字期间改属性会打断输入法，等 `show` 时补上。
        guard !hasMarkedText(), size != regularFont.pointSize else { return }
        regularFont = Self.editorFont(size: size)
        boldFont = Self.bold(regularFont)
        defaultParagraphStyle = Self.paragraph(for: regularFont)
        typingAttributes = plainAttributes
        resultsView.font = regularFont
        resultsView.boldFont = boldFont
        guard let storage = textStorage, storage.length > 0 else { return }
        storage.beginEditing()
        let all = NSRange(location: 0, length: storage.length)
        storage.addAttribute(.font, value: regularFont, range: all)
        storage.addAttribute(.paragraphStyle, value: Self.paragraph(for: regularFont), range: all)
        storage.endEditing()
        boldHeaders()
    }

    // MARK: Results

    override func textViewportLayoutControllerDidLayout(_ textViewportLayoutController: NSTextViewportLayoutController)
    {
        super.textViewportLayoutControllerDidLayout(textViewportLayoutController)
        decorateViewport()
    }

    /// 折行时，结果对齐首行基线。布局可能早于计算完成，单靠 renderingAttributesValidator 会漏掉高亮。
    private func decorateViewport() {
        defer { updateHintToolTips() }
        guard let layoutManager = textLayoutManager,
            let viewport = layoutManager.textViewportLayoutController.viewportRange
        else { return }
        let origin = textContainerOrigin
        let right = bounds.width - textContainerInset.width - (textContainer?.lineFragmentPadding ?? 0)
        let documentStart = contentStorage.documentRange.location
        var items: [ResultsView.Item] = []
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        layoutManager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else {
                return false
            }
            layoutManager.colorSyntax(
                in: fragment, contentStorage: contentStorage, lineResults: lineResults,
                markedLocation: hasMarkedText() ? markedRange().location : nil)
            let frame = fragment.layoutFragmentFrame
            top = min(top, origin.y + frame.minY)
            bottom = max(bottom, origin.y + frame.maxY)
            let line = lineResults.lineIndex(
                at: contentStorage.offset(from: documentStart, to: fragment.rangeInElement.location))
            let lines = lineResults.lines
            guard line < lines.count, let first = fragment.textLineFragments.first else { return true }
            let baseline = origin.y + frame.minY + first.typographicBounds.minY + first.glyphOrigin.y
            if let result = lines[line].result {
                items.append(
                    ResultsView.Item(
                        text: result, isBold: lines[line].isAggregate, isHint: false, width: resultsWidth,
                        baseline: baseline))
            } else if let issue = lineResults.shownIssue(onLine: line) {
                // typographicBounds 的宽度包含行尾空格，坐标相对当前布局片段。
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
        // 提示可向左延伸到正文末尾的空白处。
        resultsView.frame = NSRect(
            x: textContainerInset.width, y: top, width: right - textContainerInset.width, height: bottom - top)
        resultsView.items = items.map { item in
            var item = item
            item.baseline -= top
            return item
        }
    }

    /// 结果列不接收鼠标事件，悬停提示由文本视图处理。
    private func updateHintToolTips() {
        removeAllToolTips()
        for hint in resultsView.truncatedHints {
            addToolTip(resultsView.convert(hint.rect, to: self), owner: resultsView, userData: nil)
        }
    }

    private func boldHeaders() {
        textStorage?.boldHeaders(of: lineResults, regular: regularFont, bold: boldFont)
    }

    // MARK: Input

    /// 插入前统一换行和空格，让文本存储与计算使用相同的偏移。
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let replacementString else {
            return super.shouldChangeText(in: affectedCharRange, replacementString: nil)
        }
        let normalized = BillText.editorText(replacementString)
        guard normalized != replacementString else {
            return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        }
        if super.shouldChangeText(in: affectedCharRange, replacementString: normalized) {
            textStorage?.replaceCharacters(
                in: affectedCharRange, with: NSAttributedString(string: normalized, attributes: plainAttributes))
            didChangeText()
            setSelectedRange(NSRange(location: affectedCharRange.location + (normalized as NSString).length, length: 0))
        }
        return false
    }

    // MARK: Formatting

    /// 由 `EditorView` 提供，使用文档当前的精度和汇率校验整理结果。
    var formatter: ((_ text: String, _ line: Int?) -> String)?

    private var formatsAutomatically: Bool { UserDefaults.standard.bool(forKey: ShortcutStore.autoFormatKey) }

    @objc func formatBill(_ sender: Any?) {
        applyFormatting(line: nil)
    }

    @objc func toggleComment(_ sender: Any?) {
        toggleLinePrefix("//")
    }

    @objc func toggleHeader(_ sender: Any?) {
        toggleLinePrefix("#")
    }

    @objc func insertSum(_ sender: Any?) {
        guard !hasMarkedText(), isEditable else { return }
        breakUndoCoalescing()
        insertText("sum", replacementRange: selectedRange())
    }

    /// 自动整理参考 VS Code 的 formatOnType：回车后整理刚写完的一行。
    /// 不在自动保存或失去焦点时整理。因为失去焦点可能发生在 SwiftUI 移除编辑器的更新中，此时改文本会重入布局。
    override func insertNewline(_ sender: Any?) {
        super.insertNewline(sender)
        guard formatsAutomatically else { return }
        let line = lineResults.lineIndex(at: selectedRange().location) - 1
        if line >= 0 { applyFormatting(line: line) }
    }

    private func applyFormatting(line: Int?) {
        guard let formatter else { return }
        applyEdit(formatter(string, line))
    }

    private func toggleLinePrefix(_ prefix: String) {
        guard !hasMarkedText(), isEditable else { return }
        let nsText = string as NSString
        var selection = selectedRange()
        if selection.length > 0, NSMaxRange(selection) <= nsText.length,
            nsText.character(at: NSMaxRange(selection) - 1) == 0x0A
        {
            selection.length -= 1
        }
        let blockRange = nsText.lineRange(for: selection)
        let block = nsText.substring(with: blockRange)
        let hasTrailingNewline = block.hasSuffix("\n")
        let body = hasTrailingNewline ? String(block.dropLast()) : block
        var lines = body.components(separatedBy: "\n")
        let nonEmptyIndices = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        let targets = nonEmptyIndices.isEmpty ? Array(lines.indices) : nonEmptyIndices
        let allHavePrefix = targets.allSatisfy { index in
            lines[index].drop(while: { $0 == " " || $0 == "\t" }).hasPrefix(prefix)
        }
        for index in targets {
            let line = lines[index]
            if allHavePrefix {
                let indent = line.prefix(while: { $0 == " " || $0 == "\t" })
                var rest = line.dropFirst(indent.count).dropFirst(prefix.count)
                if rest.first == " " { rest = rest.dropFirst() }
                lines[index] = String(indent) + String(rest)
            } else {
                lines[index] = "\(prefix) \(line)"
            }
        }
        let replaced = lines.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        let updated = nsText.replacingCharacters(in: blockRange, with: replaced)
        let caret = selectedRange()
        let nextSelection: NSRange? =
            if !allHavePrefix, caret.length == 0, caret.location == blockRange.location {
                NSRange(location: blockRange.location + prefix.utf16.count + 1, length: 0)
            } else {
                nil
            }
        applyEdit(updated, selection: nextSelection)
    }

    /// 只替换有变化的一段，撤销一步即可恢复。组字期间不改文本，避免打断输入法。
    private func applyEdit(_ updated: String, selection overrideSelection: NSRange? = nil) {
        guard !hasMarkedText(), isEditable, let storage = textStorage else { return }
        guard let edit = TextReplacement(from: Array(string.utf16), to: Array(updated.utf16)) else {
            return
        }
        let range = NSRange(location: edit.range.lowerBound, length: edit.range.count)
        let replacement = String(decoding: edit.replacement, as: UTF16.self)
        let selection = selectedRange()
        let nextSelection =
            overrideSelection
            ?? {
                let start = edit.map(selection.location)
                let end = edit.map(NSMaxRange(selection))
                return NSRange(location: start, length: max(end - start, 0))
            }()
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: plainAttributes))
        didChangeText()
        setSelectedRange(nextSelection)
    }

    @objc func copyLineResult(_ sender: Any?) {
        guard let result = lineResults.result(at: selectedRange().location) else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result, forType: .string)
    }
}
