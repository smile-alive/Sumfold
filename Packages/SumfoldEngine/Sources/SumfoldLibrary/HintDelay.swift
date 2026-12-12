import SumfoldEngine

/// 插入点所在行的提示晚一点显示：打 `$10 + $5` 打到 `$10 +` 时不闪「无法计算」。其他行的提示立即显示。
public enum HintDelay {
    /// 停止输入多久之后显示被压住的提示。
    public static let interval = Duration.milliseconds(500)

    /// 一次编辑之后要压住提示的行。已经显示着的提示继续显示，改了类型也不先消失再出现。
    ///
    /// - Parameters:
    ///   - cursorLine: 编辑后插入点所在的行。
    ///   - hasIssue: 这一行编辑后有没有提示。
    ///   - wasShown: 这一行编辑前是否正显示着提示，被压住的不算。
    /// - Returns: 要压住的行；nil 表示所有提示都立即显示。
    public static func heldLine(afterEditOn cursorLine: Int, hasIssue: Bool, wasShown: Bool) -> Int? {
        hasIssue && !wasShown ? cursorLine : nil
    }

    /// 插入点移动之后还压着的行：离开被压住的行，它的提示立即显示。
    public static func heldLine(_ held: Int?, afterCursorMovedTo line: Int) -> Int? {
        held == line ? held : nil
    }

    /// 一次编辑之后，合计栏的「无法计算」要不要跟着被压住的提示一起压住，放开提示时一起显示。和 `heldLine` 同一个原则：
    /// 合计栏已经显示着「无法计算」就继续显示；这次编辑才算不出、又有行被压着时才压。只看报错行数不行：被压的行下面的
    /// `sum` 和引用它的行会跟着报错。
    ///
    /// - Parameters:
    ///   - heldLine: 这次编辑后被压住提示的行，见 `heldLine(afterEditOn:hasIssue:wasShown:)`。
    ///   - cannotCalculate: 编辑后账单算不出，即 `Evaluation.totalCannotCalculate`。
    ///   - wasShown: 合计栏编辑前是否正显示着「无法计算」，被压住的不算。
    public static func holdsTotalIssue(heldLine: Int?, cannotCalculate: Bool, wasShown: Bool) -> Bool {
        heldLine != nil && cannotCalculate && !wasShown
    }
}
