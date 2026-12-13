import AppKit
import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillEditor: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultValue
    let document: BillDocument
    @State private var totalIssueHeld = false
    @State private var isEditing = false

    var body: some View {
        let evaluation = document.evaluation
        VStack(spacing: 0) {
            if model.ratesModel.source == .builtIn {
                BuiltInRatesBanner()
                Divider()
            }
            EditorView(
                document: document, fontSize: fontSize,
                takesFocus: [model.newBillDocument, model.galleryDocument].contains(ObjectIdentifier(document)),
                onError: model.reportSaveError, onTotalIssueHeldChange: { totalIssueHeld = $0 },
                onFocusChange: { isEditing = $0 })
            Divider()
            HStack {
                Text("Total")
                    .foregroundStyle(.secondary)
                Spacer()
                switch evaluation.total {
                case .value(let total):
                    Text(total.result)
                        .monospacedDigit()
                        .textSelection(.enabled)
                case .cannotCalculate where !totalIssueHeld:
                    Text(LineIssue.cannotCalculate.hint)
                        .foregroundStyle(.secondary)
                case .cannotCalculate, .empty:
                    EmptyView()
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16)
            .frame(height: 32)
        }
        .focusedSceneValue(\.isEditingBill, isEditing)
    }
}

extension FocusedValues {
    /// 编辑区是第一响应者时为 true，作用于编辑区的菜单命令据此启用。
    @Entry var isEditingBill: Bool?
}

struct BuiltInRatesBanner: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let date = ExchangeRates.builtIn.timestamp.formatted(date: .abbreviated, time: .omitted)
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
            Text("Exchange rates are not updating. Currency conversion uses built-in rates (\(date)).")
            Spacer()
            Button("Rates Settings…") {
                model.settingsTab = .rates
                openSettings()
            }
            .controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

enum EditorFontSize: String, CaseIterable {
    case small, medium, large, dynamic

    static let storageKey = "EditorFontSize"
    static let defaultValue = EditorFontSize.small

    func pointSize(forWidth width: CGFloat) -> CGFloat {
        switch self {
        case .small: 13
        case .medium: 15
        case .large: 17
        case .dynamic:
            switch width {
            case ...400: 14
            case ...600: 13
            case ...800: 15
            default: 17
            }
        }
    }
}

struct EditorView: NSViewRepresentable {
    let document: BillDocument
    let fontSize: EditorFontSize
    let takesFocus: Bool
    let onError: (any Error) -> Void
    let onTotalIssueHeldChange: (Bool) -> Void
    let onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(document: document, onError: onError)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = EditorTextView()
        textView.fontSize = fontSize
        textView.takesFocusWhenShown = takesFocus
        textView.onTotalIssueHeldChange = onTotalIssueHeldChange
        textView.onFocusChange = onFocusChange
        textView.delegate = context.coordinator
        textView.formatter = { [document] text, line in
            // 编辑后文档已同步重算；组字等情况下文本可能尚未同步，此时让整理自己计算。
            let evaluation = text.utf16.elementsEqual(document.text.utf16) ? document.evaluation : nil
            return BillFormatter.format(
                text, line: line, precision: document.precision, rates: document.rates, evaluation: evaluation)
        }
        context.coordinator.textView = textView
        textView.load(document.text, evaluation: document.evaluation)
        context.coordinator.reloadCount = document.reloadCount
        context.coordinator.shown = document.evaluation
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? EditorTextView else { return }
        let coordinator = context.coordinator
        textView.fontSize = fontSize
        if document.reloadCount != coordinator.reloadCount {
            coordinator.reloadCount = document.reloadCount
            textView.load(document.text, evaluation: document.evaluation)
        } else if document.evaluation != coordinator.shown {
            // 只更新结果，避免重新加载文本清空撤销历史。
            textView.show(document.evaluation)
        }
        coordinator.shown = document.evaluation
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let document: BillDocument
        let onError: (any Error) -> Void
        var reloadCount = 0
        var shown: Evaluation?
        weak var textView: EditorTextView?
        // 每份账单独立管理撤销历史，重新加载时不影响窗口里的其他操作。
        private let undoManager = UndoManager()

        init(document: BillDocument, onError: @escaping (any Error) -> Void) {
            self.document = document
            self.onError = onError
            super.init()
            // TextKit 2 撤销和重做时不发送文本变化通知，需单独同步文档。
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(undoManagerDidChange), name: name, object: undoManager)
            }
        }

        func textDidChange(_ notification: Notification) {
            sync()
        }

        @objc private func undoManagerDidChange(_ notification: Notification) {
            sync()
        }

        private func sync() {
            guard let textView else { return }
            // 修改文本属性会打断输入法组字，等提交后再同步。
            guard !textView.hasMarkedText() else {
                textView.compositionDidChange()
                return
            }
            document.edit(textView.string, onError: onError)
            textView.show(document.evaluation, afterEdit: true)
            shown = document.evaluation
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }
    }
}

final class EditorTextView: NSTextView {
    private static let gutter: CGFloat = 16

    private static let defaultFont = menlo(size: 13)

    var fontSize = EditorFontSize.defaultValue {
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
    private var lineStarts = [0]
    // 计算时的 UTF-16 行首偏移。组字期间，编辑器里的行首位置可能已经改变。
    private var evaluatedLineStarts = [0]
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
        menu.addItem(withTitle: String(localized: "Cut"), action: #selector(cut(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(paste(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Format Bill"), action: #selector(formatBill(_:)), keyEquivalent: "")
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
        lineStarts = currentLineStarts()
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
        lineStarts = currentLineStarts()
        decorateViewport()
    }

    private func currentLineStarts() -> [Int] {
        var starts = [0]
        for (offset, unit) in string.utf16.enumerated() where unit == 0x0A {
            starts.append(offset + 1)
        }
        return starts
    }

    // MARK: Width

    private var resultsWidth: CGFloat {
        min(max(bounds.width * 0.35, 120), 320)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        applyFontSize()
        let width = max(newSize.width - 2 * textContainerInset.width - resultsWidth - Self.gutter, 40)
        if let textContainer, textContainer.size.width != width {
            textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
    }

    // MARK: Font

    private static func menlo(size: CGFloat) -> NSFont {
        NSFont(name: "Menlo", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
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
        let size = fontSize.pointSize(forWidth: bounds.width)
        guard size != regularFont.pointSize else { return }
        regularFont = Self.menlo(size: size)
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
        var low = 0
        var high = lineStarts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if lineStarts[middle] <= offset { low = middle } else { high = middle }
        }
        return low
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

    private var formatsAutomatically: Bool { UserDefaults.standard.bool(forKey: FormatSettings.autoFormatKey) }

    @objc func formatBill(_ sender: Any?) {
        applyFormatting(line: nil)
    }

    /// 自动整理参考 VS Code 的 formatOnType：回车后整理刚写完的一行。
    /// 不在自动保存或失去焦点时整理：失去焦点可能发生在 SwiftUI 移除编辑器的更新中，此时改文本会重入布局。
    override func insertNewline(_ sender: Any?) {
        super.insertNewline(sender)
        guard formatsAutomatically else { return }
        let line = lineIndex(at: selectedRange().location) - 1
        if line >= 0 { applyFormatting(line: line) }
    }

    /// 只替换有变化的一段，撤销一步即可恢复。组字期间不整理，避免打断输入法。
    private func applyFormatting(line: Int?) {
        guard !hasMarkedText(), isEditable, let formatter, let storage = textStorage else { return }
        guard let edit = TextReplacement(from: Array(string.utf16), to: Array(formatter(string, line).utf16)) else {
            return
        }
        let range = NSRange(location: edit.range.lowerBound, length: edit.range.count)
        let replacement = String(decoding: edit.replacement, as: UTF16.self)
        let selection = selectedRange()
        let start = edit.map(selection.location)
        let end = edit.map(NSMaxRange(selection))
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: plainAttributes))
        didChangeText()
        setSelectedRange(NSRange(location: start, length: max(end - start, 0)))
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

final class ResultsView: NSView {
    struct Item {
        var text: String
        var isBold: Bool
        var isHint: Bool
        /// 从右边缘向左计算。
        var width: CGFloat
        var baseline: CGFloat
    }

    private static let resultLabel = String(localized: "Result")
    private static let hintLabel = String(localized: "Hint")

    /// 先设置 frame，悬停提示和无障碍元素都依赖右边缘的位置。
    var items: [Item] = [] {
        didSet {
            needsDisplay = true
            truncatedHints = items.filter { $0.isHint && plainText($0).size().width > $0.width }
                .map { (frame(of: $0), $0.text) }
            updateResultElements()
        }
    }
    var font: NSFont
    var boldFont: NSFont
    private(set) var truncatedHints: [(rect: NSRect, text: String)] = []
    /// 复用无障碍元素，避免重新布局时 VoiceOver 丢失焦点。
    private(set) var resultElements: [ResultElement] = []

    init(font: NSFont, boldFont: NSFont) {
        self.font = font
        self.boldFont = boldFont
        super.init(frame: .zero)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for item in items {
            let string = attributedText(item)
            let width = string.size().width
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath.clip(NSRect(x: bounds.width - item.width, y: 0, width: item.width, height: bounds.height))
            // 未指定 .usesLineFragmentOrigin 时，矩形原点在文字基线上。
            string.draw(with: NSRect(x: bounds.width - width, y: item.baseline, width: width, height: 0), options: [])
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// 只给提示加省略号。数字从左侧裁剪，避免截掉末位后看起来仍是完整金额。
    private func attributedText(_ item: Item) -> NSAttributedString {
        var string = plainText(item)
        guard item.isHint else { return string }
        var text = item.text
        while string.size().width > item.width, !text.isEmpty {
            text.removeLast()
            string = NSAttributedString(string: text + "…", attributes: attributes(item))
        }
        return string
    }

    private func plainText(_ item: Item) -> NSAttributedString {
        NSAttributedString(string: item.text, attributes: attributes(item))
    }

    private func attributes(_ item: Item) -> [NSAttributedString.Key: Any] {
        [
            .font: item.isBold ? boldFont : font,
            .foregroundColor: item.isHint ? NSColor.secondaryLabelColor : NSColor.controlAccentColor,
        ]
    }

    private func frame(of item: Item) -> NSRect {
        let font = item.isBold ? boldFont : font
        let width = min(attributedText(item).size().width, item.width)
        return NSRect(
            x: bounds.width - width, y: item.baseline - font.ascender, width: width,
            height: font.ascender - font.descender)
    }

    // NSTextView 不会自动把子视图列入无障碍树，需通过 accessibilityChildren 提供结果。
    override func isAccessibilityElement() -> Bool { false }

    private func updateResultElements() {
        guard let textView = superview else { return }
        while resultElements.count < items.count {
            let element = ResultElement(view: self)
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityParent(textView)
            resultElements.append(element)
        }
        resultElements.removeLast(resultElements.count - items.count)
        for (element, item) in zip(resultElements, items) {
            element.setAccessibilityLabel(item.isHint ? Self.hintLabel : Self.resultLabel)
            element.setAccessibilityValue(item.text)
            element.rect = frame(of: item)
        }
    }
}

/// 查询时再换算屏幕坐标，避免滚动后位置过期。由 AppKit 处理翻转视图的纵轴。
/// 无障碍回调没有 actor 隔离，但 AppKit 在主线程调用它。
nonisolated final class ResultElement: NSAccessibilityElement {
    private weak var view: NSView?
    var rect = NSRect.zero

    init(view: NSView) {
        self.view = view
        super.init()
    }

    override func accessibilityFrame() -> NSRect {
        let (view, rect) = (view, rect)
        return MainActor.assumeIsolated {
            guard let view, let window = view.window else { return .zero }
            return window.convertToScreen(view.convert(rect, to: nil))
        }
    }
}

extension ResultsView: NSViewToolTipOwner {
    func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        let point = convert(point, from: view)
        return truncatedHints.first { $0.rect.contains(point) }?.text ?? ""
    }
}

extension LineIssue {
    var hint: String {
        switch self {
        case .cannotCalculate: String(localized: "Can't calculate")
        case .nameIsReserved(let name): String(localized: "\"\(name)\" is reserved")
        case .nameStartsWithDigit: String(localized: "Names can't start with a digit")
        case .unknownWord(let word): String(localized: "Unknown \"\(word)\"")
        case .sumMixesNumbers(let line): String(localized: "Line \(line) has no currency and can't be added to amounts")
        }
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
