import AppKit
import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BillEditor: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage(EditorFontSize.storageKey) private var fontSize = EditorFontSize.defaultValue
    let document: BillDocument
    /// 编辑区正压着提示，合计栏的「无法计算」跟着延迟（`HintDelay.holdsTotalIssue`）。调用方按账单给本视图换 identity，
    /// 它不会带到别的账单。
    @State private var totalIssueHeld = false

    var body: some View {
        let evaluation = document.evaluation
        VStack(spacing: 0) {
            if model.ratesSource == .builtIn {
                BuiltInRatesBanner()
                Divider()
            }
            EditorView(
                document: document, fontSize: fontSize, takesFocus: model.newBillDocument == ObjectIdentifier(document),
                onError: model.reportSaveError, onTotalIssueHeldChange: { totalIssueHeld = $0 })
            Divider()
            // 底部栏显示账单的值，即全部金额行之和（docs/rules.md 第 9 节）。
            HStack {
                Text("Total")
                    .foregroundStyle(.secondary)
                Spacer()
                if let total = evaluation.total {
                    Text(total.result)
                        .monospacedDigit()
                        .textSelection(.enabled)
                } else if evaluation.totalCannotCalculate, !totalIssueHeld {
                    Text(LineIssue.cannotCalculate.hint)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16)
            .frame(height: 32)
        }
    }
}

/// 没有实时汇率时编辑区顶部的提示（docs/prd.md 3.4，没填 App ID 时用内置汇率，见 5.7）。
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

/// 编辑区字号档位（docs/prd.md 3.1）。
enum EditorFontSize: String, CaseIterable {
    case small, medium, large, dynamic

    static let storageKey = "EditorFontSize"
    static let defaultValue = EditorFontSize.small

    /// - Parameter width: 编辑区宽度，只有动态档用到。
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
    /// 新建的账单直接能打字，不用先点编辑区。
    let takesFocus: Bool
    let onError: (any Error) -> Void
    let onTotalIssueHeldChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(document: document, onError: onError)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = EditorTextView()
        textView.fontSize = fontSize
        textView.takesFocusWhenShown = takesFocus
        textView.onTotalIssueHeldChange = onTotalIssueHeldChange
        textView.delegate = context.coordinator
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
        // 只有从磁盘重新载入才替换文本；用户编辑的内容本来就在 text view 里。
        if document.reloadCount != coordinator.reloadCount {
            coordinator.reloadCount = document.reloadCount
            textView.load(document.text, evaluation: document.evaluation)
        } else if document.evaluation != coordinator.shown {
            // 文本不变、结果变了（换精度或汇率）；用 show 而不是 load，保留 load 会清掉的撤销历史。
            textView.show(document.evaluation)
        }
        coordinator.shown = document.evaluation
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let document: BillDocument
        let onError: (any Error) -> Void
        var reloadCount = 0
        /// 最近一次交给 text view 的结果，结果变了才重画。
        var shown: Evaluation?
        weak var textView: EditorTextView?
        /// 每个账单一个，重新载入时只清它，不影响窗口里其他撤销动作。
        private let undoManager = UndoManager()

        init(document: BillDocument, onError: @escaping (any Error) -> Void) {
            self.document = document
            self.onError = onError
            super.init()
            // TextKit 2 的 text view 在撤销和重做时不发文本变化通知，没有这两个监听，document、结果和自动保存
            // 会停留在撤销前的文本。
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
            // 输入法（如拼音）组字期间，marked text 还不算用户的文本，此时改 storage 属性会打断组字。
            // 提交后会再发一次变化。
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

/// 纯文本 TextKit 2 编辑器，右侧是结果列（docs/prd.md 3）。
final class EditorTextView: NSTextView {
    /// 表达式末尾与结果列、提示之间的间距。
    private static let gutter: CGFloat = 16

    private static let defaultFont = menlo(size: 13)

    var fontSize = EditorFontSize.defaultValue {
        didSet { applyFontSize() }
    }
    /// 第一次进入窗口时成为 first responder，只生效一次。
    var takesFocusWhenShown = false
    private var regularFont = defaultFont
    private var boldFont = bold(defaultFont)
    private var plainAttributes: [NSAttributedString.Key: Any] {
        [.font: regularFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.paragraph(for: regularFont)]
    }

    private let contentStorage: NSTextContentStorage
    private let resultsView = ResultsView(font: defaultFont, boldFont: bold(defaultFont))
    private var lines: [LineEvaluation] = []
    /// 当前文本每行起始的 UTF-16 偏移，用来找出 layout fragment 属于哪一行。
    private var lineStarts = [0]
    /// `lines` 所依据文本的同样偏移，span 的偏移相对于它。只在输入法组字期间与 `lineStarts` 不同。
    private var evaluatedLineStarts = [0]
    /// 提示暂时不显示的行，规则见 `HintDelay`。
    private var heldHintLine: Int?
    /// `totalIssueHeld` 变了时调用。
    var onTotalIssueHeldChange: ((Bool) -> Void)?
    /// 合计栏的「无法计算」跟着 `heldHintLine` 暂时不显示，规则见 `HintDelay.holdsTotalIssue`。
    private var totalIssueHeld = false {
        didSet {
            guard totalIssueHeld != oldValue else { return }
            // 压住要和这次编辑的结果同一帧告诉合计栏，否则它先闪一下「无法计算」；压住只发生在用户编辑后的 sync 里。
            // 放开可能发生在 updateNSView 里，那时同步改 SwiftUI 状态是在视图更新中改状态，所以晚一轮再报，
            // 报的是那时的值，不会盖掉期间新的压住。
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
    /// 最近一次显示的结果算不出账单的值，下一次编辑据此判断合计栏原先是否显示着「无法计算」。
    private var totalCannotCalculate = false
    private var releaseHintTask: Task<Void, Never>?

    init() {
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        // 容器宽度改由 setFrameSize 扣除结果列后设置。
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
        // 表达式不是散文：任何自动替换或补全都会改变计算内容。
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
        // 否则 macOS 会在行内显示它自己的结果，和结果列并排。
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

    /// 替换全部文本，用于刚打开或从磁盘重新载入的账单。同时清空撤销历史，旧动作指向的文本已不存在。
    func load(_ text: String, evaluation: Evaluation) {
        let selection = selectedRange()
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: plainAttributes))
        undoManager?.removeAllActions()
        let length = (text as NSString).length
        setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        show(evaluation)
    }

    /// - Parameter afterEdit: 用户刚编辑过文本。只有这时插入点所在行新出现的提示才延迟显示；打开、重新载入、换小数位数或
    ///   汇率时立即显示。
    func show(_ evaluation: Evaluation, afterEdit: Bool = false) {
        // 组字期间 storage 里有 marked text，结果的偏移对不上，boldHeaders 会越界；提交后 sync 会再来一次。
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
        totalCannotCalculate = evaluation.totalCannotCalculate
        // shortcut: 按行号对比编辑前后的提示，在有提示的行首回车或退格并行时行号错开，已显示的提示会空半秒；
        // 用户觉得闪时改成按编辑范围换算编辑前的行号。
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
        // 离编辑处很远的结果（例如下方的 `sum`）会变化，而它所在行不会重新布局。
        decorateViewport()
        announceCursorLineResult(ifChangedFrom: spokenBefore)
    }

    /// 压住 `line` 的提示，停止输入 `HintDelay.interval` 后显示；每次编辑重新计时。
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
        // 编辑引起的选区变化可能早于这次编辑的 show，那时 lineStarts 还是旧文本的，在行尾打字会被误判成换了行；
        // 等这一轮事件处理完、show 跑过之后再判断。
        Task { [weak self] in
            guard let self,
                HintDelay.heldLine(heldHintLine, afterCursorMovedTo: lineIndex(at: selectedRange().location)) == nil
            else { return }
            releaseHeldHint()
        }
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

    /// 插入点所在行显示的结果或提示。被压住的提示还没显示，不念。
    private var cursorLineSpokenResult: String? {
        let line = lineIndex(at: selectedRange().location)
        guard line < lines.count else { return nil }
        return lines[line].result ?? (line == heldHintLine ? nil : lines[line].issue?.hint)
    }

    /// 结果列是画出来的，VoiceOver 不会自己发现它变了。只播报插入点所在行，其他行的变化（例如下方的 `sum`）
    /// 每次按键都念会盖住打字回显。
    private func announceCursorLineResult(ifChangedFrom before: String?) {
        guard window?.firstResponder === self, let after = cursorLineSpokenResult, after != before else { return }
        // AppKit 头文件要求这条通知发给 application 元素。
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: after, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// 输入法组字期间，让 marked text 下方的行保持各自的结果和颜色；提交后计算结果再同步。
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

    /// 随编辑区宽度调整：窗口窄时给表达式留足空间，窗口宽时给结果更多空间。
    private var resultsWidth: CGFloat {
        min(max(bounds.width * 0.35, 120), 320)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // 动态档跟着编辑区宽度换字号。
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

    /// 行距随字号缩放，整行高约为字号的 1.5 倍；用 lineSpacing 而不是 lineHeightMultiple，插入点和结果的 baseline 不会被拉高。
    private static func paragraph(for font: NSFont) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (font.pointSize * 0.35).rounded()
        return style
    }

    private static func bold(_ font: NSFont) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
    }

    /// 直接改文本存储的字体属性而不是 `load`，撤销历史和选区都保留。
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
        // 旧字号的粗体也要先换掉，boldHeaders 只认当前这一种粗体。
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

    /// 给已布局的行上色，并把每行的结果放在其段落首个 line fragment 的 baseline 上，
    /// 折行的表达式因此结果在第一行。
    ///
    /// 在每次 viewport 布局后运行，而不是放进 `renderingAttributesValidator`：计算结果还是旧文本时布局的
    /// fragment 不会再被校验，会一直没有颜色。
    private func decorateViewport() {
        defer { updateHintToolTips() }
        guard let layoutManager = textLayoutManager,
            let viewport = layoutManager.textViewportLayoutController.viewportRange
        else { return }
        let origin = textContainerOrigin
        let right = bounds.width - textContainerInset.width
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
                // typographicBounds 相对 layout fragment，宽度是字形宽度（含行尾空格），不是容器宽度。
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
        // 横向覆盖整个正文宽度，提示才能向左用到正文末尾空出来的位置；每项自己的 width 限定它画多宽。
        resultsView.frame = NSRect(
            x: textContainerInset.width, y: top, width: right - textContainerInset.width, height: bottom - top)
        resultsView.items = items.map { item in
            var item = item
            item.baseline -= top
            return item
        }
    }

    /// 截断的提示悬停时显示全文。挂在 text view 上而不是结果列上：结果列不接收鼠标，点击要穿透到这里。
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

    /// 用 rendering attributes 上色，它不改变布局，所以长账单每次按键重新上色也不会跳动滚动位置。
    private func colorSyntax(in fragment: NSTextLayoutFragment) {
        guard let layoutManager = textLayoutManager else { return }
        let documentStart = contentStorage.documentRange.location
        let paragraph = fragment.rangeInElement
        let start = contentStorage.offset(from: documentStart, to: paragraph.location)
        let length = contentStorage.offset(from: paragraph.location, to: paragraph.endLocation)
        let line = lineIndex(at: start)
        // 输入法自己绘制 marked text；提交前不动这一行。
        if hasMarkedText(), NSLocationInRange(markedRange().location, NSRange(location: start, length: length + 1)) {
            return
        }
        // 清掉已不再是数字、币种或变量的词的颜色。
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

    /// 标题加粗（docs/prd.md 3.1）。字体属于布局而非 rendering，所以写进 text storage，且只改字重有变化的范围。
    private func boldHeaders() {
        guard let storage = textStorage else { return }
        var headers = IndexSet()
        for line in lines {
            for span in line.spans where span.category == .header {
                headers.insert(integersIn: span.range)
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

    /// 粘贴、拖入和 Option-Space 之类的键入字符都经过这里。含 CR、U+2028 或 NBSP 的文本会让 storage 与保存、
    /// 计算的内容不一致，所以规范化后再插入。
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

    /// 复制插入点所在行的结果（⇧⌘C）。提示不是结果，不复制。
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

/// 右对齐绘制可见行的结果（强调色）和提示（次要文字色，docs/prd.md 3.2、3.4）。它是 text view 的子视图，两次布局之间随文本
/// 滚动；横向覆盖整个正文宽度，纵向只覆盖已布局的行，不是整个文档高度。
final class ResultsView: NSView {
    struct Item {
        var text: String
        var isBold: Bool
        var isHint: Bool
        /// 从右边缘向左最多能占的宽度：结果是结果列宽度，提示见 `ResultColumn.hintWidth`。
        var width: CGFloat
        /// 相对本视图顶部。
        var baseline: CGFloat
    }

    private static let resultLabel = String(localized: "Result")
    private static let hintLabel = String(localized: "Hint")

    /// 赋值前先设好 frame：tooltip 和无障碍元素的位置都按当时的右边缘算。
    var items: [Item] = [] {
        didSet {
            needsDisplay = true
            truncatedHints = items.filter { $0.isHint && plainText($0).size().width > $0.width }
                .map { (frame(of: $0), $0.text) }
            updateResultElements()
        }
    }
    // 换字号会重新布局，之后的 items 赋值触发重绘，这里不用再标记。
    var font: NSFont
    var boldFont: NSFont
    /// 显示不全的提示和它们在本视图里的位置，text view 据此挂 tooltip。
    private(set) var truncatedHints: [(rect: NSRect, text: String)] = []
    /// 跨布局复用：每次查询都新建元素，VoiceOver 会当成新元素，焦点和朗读位置跟着跳。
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

    /// 点击穿透给下面的 text view，由它把插入点放到对应行。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for item in items {
            let string = attributedText(item)
            let width = string.size().width
            NSGraphicsContext.saveGraphicsState()
            // 本视图比结果列宽，超宽的结果要在这里裁到 item.width，不能画进正文。
            NSBezierPath.clip(NSRect(x: bounds.width - item.width, y: 0, width: item.width, height: bounds.height))
            // 不带 .usesLineFragmentOrigin 时，矩形的原点是 baseline。
            string.draw(with: NSRect(x: bounds.width - width, y: item.baseline, width: width, height: 0), options: [])
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// 超出 `item.width` 时，提示截掉末尾加省略号；结果不截，从左边裁掉，以免显示一个看起来完整的错数。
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

    // VoiceOver 逐项读出结果和提示，读的是完整文字，不受截断影响；标签区分「结果」和「提示」。
    // NSTextView 不把子视图列进无障碍树，所以元素挂在 text view 下，由它的 accessibilityChildren 交出去。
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

/// 结果列的一项。位置在被查询时才换算成屏幕坐标：窗口移动、文本滚动后不会过期，进窗口之前也不用算。
/// 用 `convert(_:to: nil)` 换到窗口坐标再换到屏幕坐标，flipped 视图的 y 轴由 AppKit 处理；按父视图空间设置的位置
/// 在 flipped 的 text view 里会上下颠倒。AppKit 的无障碍方法不带 actor 隔离，但只在主线程上调用。
nonisolated final class ResultElement: NSAccessibilityElement {
    private weak var view: NSView?
    /// 在 `view` 里的位置。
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
    /// 结果栏里代替结果显示的提示文字，跟随界面语言。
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

/// 语法颜色只用系统动态色，深浅色和「增强对比度」由系统处理。变量和币种在浅色、深色下对 `textBackgroundColor`
/// 都不低于 4.5:1（`systemBlue`、`systemTeal` 在浅色下不够）；注释是次要信息，3:1 即可；数字和标题用
/// 正文色，标题靠粗体区分。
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
