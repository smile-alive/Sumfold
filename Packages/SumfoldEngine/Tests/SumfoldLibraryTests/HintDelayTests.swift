import SumfoldEngine
import SumfoldLibrary
import Testing

struct HintDelayTests {
    @Test func aNewHintOnTheCursorLineIsHeld() {
        #expect(HintDelay.heldLine(afterEditOn: 3, hasIssue: true, wasShown: false) == 3)
    }

    @Test func aHintAlreadyShownStaysShown() {
        #expect(HintDelay.heldLine(afterEditOn: 3, hasIssue: true, wasShown: true) == nil)
    }

    @Test func aLineWithoutHintHoldsNothing() {
        #expect(HintDelay.heldLine(afterEditOn: 3, hasIssue: false, wasShown: false) == nil)
        #expect(HintDelay.heldLine(afterEditOn: 3, hasIssue: false, wasShown: true) == nil)
    }

    @Test func leavingTheHeldLineShowsItsHint() {
        #expect(HintDelay.heldLine(3, afterCursorMovedTo: 4) == nil)
        #expect(HintDelay.heldLine(3, afterCursorMovedTo: 3) == 3)
        #expect(HintDelay.heldLine(nil, afterCursorMovedTo: 3) == nil)
    }

    private func holdsTotalIssue(editing before: String, into after: String, onLine line: Int) -> Bool {
        let old = Calculator.evaluate(before)
        let new = Calculator.evaluate(after)
        let held = HintDelay.heldLine(
            afterEditOn: line, hasIssue: new.lines[line].issue != nil, wasShown: old.lines[line].issue != nil)
        return HintDelay.holdsTotalIssue(
            heldLine: held, cannotCalculate: new.total == .cannotCalculate, wasShown: old.total == .cannotCalculate)
    }

    @Test func totalIssueWaitsForTheHeldHint() {
        #expect(holdsTotalIssue(editing: "$10\n$10", into: "$10\n$10 +", onLine: 1))
    }

    @Test func totalIssueWaitsEvenWhenASumBelowAlsoFails() {
        #expect(holdsTotalIssue(editing: "$10\n$10\n小计 = sum", into: "$10\n$10 +\n小计 = sum", onLine: 1))
    }

    @Test func totalIssueAlreadyShownStaysShown() {
        #expect(!holdsTotalIssue(editing: "午饭\n$10", into: "午饭\n$10 +", onLine: 1))
    }

    @Test func totalIssueFromAMissingRateShowsAtOnce() {
        #expect(!holdsTotalIssue(editing: "$5\n", into: "$5\n¥10", onLine: 1))
    }

    @Test func nothingHeldShowsTheTotalIssueAtOnce() {
        #expect(!HintDelay.holdsTotalIssue(heldLine: nil, cannotCalculate: true, wasShown: false))
    }
}
