import AppKit
import SumfoldEngine
import SumfoldLibrary

final class EditorTextView: NSTextView {
    private static let gutter: CGFloat = 16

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
    private var lines: [LineEvaluation] = []
    private var lineStarts = LineStarts("")
    // 计算时的行首偏移。组字期间，编辑器里的行首位置可能已经改变。
    private var evaluatedLineStarts = LineStarts("")
    private var heldHintLine: Int?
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

    private var totalIssueHeld = false {
        didSet {
            guard totalIssueHeld != oldValue else { return }
            // 编辑时立即隐藏合计错误，避免闪烁。若在 updateNSView 中恢复显示，
            // 需等视图更新结束后读取最新状态，以免覆盖下一次编辑。
            if totalIssueHeld {
                onTotalIssueHeldChange?(true)
            } else {
                Task { [weak self] in
                    guard let self else { return }
                    onTotalIssueHeldChange?(totalIssueHeld)
                }
            }
        }
    }
    private var totalCannotCalculate = false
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
        textContainerInset = NSSize(width: 12, height: 12)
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
        let before = lines
        lines = evaluation.lines
        lineStarts = LineStarts(string)
        evaluatedLineStarts = lineStarts
        let cursorLine = lineIndex(at: selectedRange().location)
        let totalIssueWasShown = totalCannotCalculate && !totalIssueHeld
        totalCannotCalculate = evaluation.total == .cannotCalculate
        // 拆分或合并行时，行号变化可能让旧提示再次延迟。若出现闪烁，按编辑范围换算原行号。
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
        // 下方的 `sum` 即使没有重新布局，也可能需要更新结果。
        decorateViewport()
        announceCursorLineResult(ifChangedFrom: spokenBefore)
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
        let spokenBefore = cursorLineSpokenResult
        heldHintLine = nil
        totalIssueHeld = false
        decorateViewport()
        announceCursorLineResult(ifChangedFrom: spokenBefore)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard heldHintLine != nil else { return }
        // 选区通知可能早于行首偏移更新，下一轮再判断是否换行。
        Task { [weak self] in
            guard let self,
                HintDelay.heldLine(heldHintLine, afterCursorMovedTo: lineIndex(at: selectedRange().location)) == nil
            else { return }
            releaseHeldHint()
        }
    }

    // makeNSView 写入正文会同步输入上下文，输入法停用旧会话时嵌套运行 run loop，SwiftUI 布局因此重入而崩溃。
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
        let line = lineIndex(at: selectedRange().location)
        guard line < lines.count else { return nil }
        return lines[line].result ?? (line == heldHintLine ? nil : lines[line].issue?.hint)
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
        lineStarts = LineStarts(string)
        decorateViewport()
    }

    // MARK: Width

    private var resultsWidth: CGFloat {
        min(max(bounds.width * 0.35, 120), 320)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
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
        guard size != regularFont.pointSize else { return }
        regularFont = Self.editorFont(size: size)
        boldFont = Self.bold(regularFont)
        defaultParagraphStyle = Self.paragraph(for: regularFont)
        typingAttributes = plainAttributes
        resultsView.font = regularFont
        resultsView.boldFont = boldFont
        guard let storage = textStorage, storage.length > 0 else { return }
        // boldHeaders 只识别当前字号的粗体。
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
            colorSyntax(in: fragment)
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

    private func lineIndex(at offset: Int) -> Int {
        lineStarts.line(at: offset)
    }

    // MARK: Syntax

    /// 渲染属性不触发布局，重新上色时滚动位置保持不变。
    private func colorSyntax(in fragment: NSTextLayoutFragment) {
        guard let layoutManager = textLayoutManager else { return }
        let documentStart = contentStorage.documentRange.location
        let paragraph = fragment.rangeInElement
        let start = contentStorage.offset(from: documentStart, to: paragraph.location)
        let length = contentStorage.offset(from: paragraph.location, to: paragraph.endLocation)
        let line = lineIndex(at: start)
        if hasMarkedText(), NSLocationInRange(markedRange().location, NSRange(location: start, length: length + 1)) {
            return
        }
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
        guard let storage = textStorage else { return }
        var headers = IndexSet()
        // addAttribute 遇到越界范围会抛出 NSRangeException。
        let length = storage.length
        for line in lines {
            for span in line.spans where span.category == .header {
                headers.insert(integersIn: span.range.clamped(to: 0..<length))
            }
        }
        var bold = IndexSet()
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if (value as? NSFont) == boldFont {
                bold.insert(integersIn: range.location..<NSMaxRange(range))
            }
        }
        let toBold = headers.subtracting(bold)
        let toRegular = bold.subtracting(headers)
        guard !toBold.isEmpty || !toRegular.isEmpty else { return }
        storage.beginEditing()
        for range in toBold.rangeView {
            storage.addAttribute(.font, value: boldFont, range: NSRange(range))
        }
        for range in toRegular.rangeView {
            storage.addAttribute(.font, value: regularFont, range: NSRange(range))
        }
        storage.endEditing()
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
    /// 不在自动保存或失去焦点时整理：失去焦点可能发生在 SwiftUI 移除编辑器的更新中，此时改文本会重入布局。
    override func insertNewline(_ sender: Any?) {
        super.insertNewline(sender)
        guard formatsAutomatically else { return }
        let line = lineIndex(at: selectedRange().location) - 1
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
        let line = lineIndex(at: selectedRange().location)
        guard line < lines.count, let result = lines[line].result else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result, forType: .string)
    }
}

/// 变量和币种在深浅背景下的对比度须达到 4.5:1，注释须达到 3:1。
enum SyntaxColor {
    static func color(for category: SyntaxCategory) -> NSColor {
        switch category {
        case .variable: .linkColor
        case .number: .labelColor
        case .currency: .systemIndigo
        case .comment: .secondaryLabelColor
        case .header: .labelColor
        }
    }
}
