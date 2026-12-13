import SumfoldEngine

/// 只延迟光标所在行的新提示，避免输入未完成时闪烁。
public enum HintDelay {
    public static let interval = Duration.milliseconds(500)

    /// `wasShown` 指编辑前已经显示的提示，不含仍在等待的提示。
    public static func heldLine(afterEditOn cursorLine: Int, hasIssue: Bool, wasShown: Bool) -> Int? {
        hasIssue && !wasShown ? cursorLine : nil
    }

    public static func heldLine(_ held: Int?, afterCursorMovedTo line: Int) -> Int? {
        held == line ? held : nil
    }

    /// 合计错误随行内提示一起延迟。不能按报错行数判断，因为 `sum` 和变量引用也可能跟着报错。
    public static func holdsTotalIssue(heldLine: Int?, cannotCalculate: Bool, wasShown: Bool) -> Bool {
        heldLine != nil && cannotCalculate && !wasShown
    }
}
