import SumfoldEngine
import SumfoldLibrary
import Testing

struct LineResultsTests {
    private func show(_ text: String, in results: inout LineResults, afterEdit: Bool = true) {
        results.show(Calculator.evaluate(text), text: text, cursor: text.utf16.count, afterEdit: afterEdit)
    }

    /// 从 `$10\n$10` 编辑出第二行的错误，光标在第二行末尾。
    private func editedIntoError() -> LineResults {
        var results = LineResults()
        show("$10\n$10", in: &results, afterEdit: false)
        show("$10\n$10 +", in: &results)
        return results
    }

    @Test func aNewErrorHoldsTheLineAndTheTotal() {
        let results = editedIntoError()
        #expect(results.heldLine == 1)
        #expect(results.isTotalIssueHeld)
        #expect(results.shownIssue(onLine: 1) == nil)
    }

    @Test func anErrorShownBeforeTheEditIsNotHeld() {
        var results = LineResults()
        show("$10\n$10 +", in: &results, afterEdit: false)
        show("$10\n$10 + ", in: &results)
        #expect(results.heldLine == nil)
        #expect(!results.isTotalIssueHeld)
        #expect(results.shownIssue(onLine: 1) != nil)
    }

    @Test func anErrorStillHeldStaysHeldThroughTheNextEdit() {
        var results = editedIntoError()
        show("$10\n$10 + ", in: &results)
        #expect(results.heldLine == 1)
        #expect(results.isTotalIssueHeld)
    }

    @Test func resultsThatDoNotFollowAnEditHoldNothing() {
        var results = LineResults()
        show("$10\n$10 +", in: &results, afterEdit: false)
        #expect(results.heldLine == nil)
        #expect(!results.isTotalIssueHeld)
        #expect(results.shownIssue(onLine: 1) != nil)
    }

    @Test func releasingTheHoldShowsTheError() {
        var results = editedIntoError()
        results.releaseHold()
        #expect(results.heldLine == nil)
        #expect(!results.isTotalIssueHeld)
        #expect(results.shownIssue(onLine: 1) == results.lines[1].issue)
    }

    @Test func onlyLeavingTheHeldLineReleasesIt() {
        let results = editedIntoError()
        #expect(!results.releasesHold(cursor: 4))
        #expect(results.releasesHold(cursor: 0))
        #expect(!LineResults().releasesHold(cursor: 0))
    }

    @Test func compositionMovesOnlyTheCurrentLineStarts() {
        var results = LineResults()
        show("$10\n$20", in: &results, afterEdit: false)
        results.textDidChange("$10ni\n$20")
        #expect(results.lineStarts == LineStarts("$10ni\n$20"))
        #expect(results.evaluatedLineStarts == LineStarts("$10\n$20"))
    }

    @Test func linesBeyondTheEvaluationHaveNothing() {
        var results = LineResults()
        show("$10", in: &results, afterEdit: false)
        results.textDidChange("$10\n")
        #expect(results.result(at: 0) == results.lines[0].result)
        #expect(results.result(at: 4) == nil)
        #expect(results.shownIssue(onLine: 1) == nil)
    }
}
