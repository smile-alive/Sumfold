import SumfoldEngine

/// 编辑器按行显示的计算结果，以及哪些提示还在等待。计时、回调和绘制由各端的视图负责。
public struct LineResults: Sendable {
    public private(set) var lines: [LineEvaluation] = []
    public private(set) var lineStarts = LineStarts("")
    /// 计算时的行首偏移。组字期间，编辑器里的行首位置可能已经改变。
    public private(set) var evaluatedLineStarts = LineStarts("")
    public private(set) var heldLine: Int?
    public private(set) var isTotalIssueHeld = false
    private var totalCannotCalculate = false

    public init() {}

    /// `text` 须与 `evaluation` 对应，组字期间改用 `textDidChange`。
    public mutating func show(_ evaluation: Evaluation, text: String, cursor: Int, afterEdit: Bool) {
        let before = lines
        lines = evaluation.lines
        lineStarts = LineStarts(text)
        evaluatedLineStarts = lineStarts
        let cursorLine = lineIndex(at: cursor)
        let totalIssueWasShown = totalCannotCalculate && !isTotalIssueHeld
        totalCannotCalculate = evaluation.total == .cannotCalculate
        // 拆分或合并行时，行号变化可能让旧提示再次延迟。若出现闪烁，按编辑范围换算原行号。
        heldLine =
            afterEdit
            ? HintDelay.heldLine(
                afterEditOn: cursorLine, hasIssue: cursorLine < lines.count && lines[cursorLine].issue != nil,
                wasShown: cursorLine < before.count && before[cursorLine].issue != nil && heldLine != cursorLine)
            : nil
        isTotalIssueHeld = HintDelay.holdsTotalIssue(
            heldLine: heldLine, cannotCalculate: totalCannotCalculate, wasShown: totalIssueWasShown)
    }

    /// 组字期间结果还是旧的，只有行首位置随文本更新。
    public mutating func textDidChange(_ text: String) {
        lineStarts = LineStarts(text)
    }

    public mutating func releaseHold() {
        heldLine = nil
        isTotalIssueHeld = false
    }

    public func releasesHold(cursor: Int) -> Bool {
        heldLine != nil && HintDelay.heldLine(heldLine, afterCursorMovedTo: lineIndex(at: cursor)) == nil
    }

    public func lineIndex(at offset: Int) -> Int {
        lineStarts.line(at: offset)
    }

    public func result(at offset: Int) -> String? {
        let line = lineIndex(at: offset)
        return line < lines.count ? lines[line].result : nil
    }

    /// 还在等待的提示返回 nil。
    public func shownIssue(onLine line: Int) -> LineIssue? {
        line < lines.count && line != heldLine ? lines[line].issue : nil
    }
}
