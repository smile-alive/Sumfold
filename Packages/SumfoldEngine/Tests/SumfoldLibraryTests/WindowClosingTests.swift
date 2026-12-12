import SumfoldLibrary
import Testing

struct WindowClosingTests {
    @Test func onlyClosingTheMainWindowWithoutAStatusItemQuits() {
        #expect(WindowClosing.quitsApp(closingMainWindow: true, showsStatusItem: false))
        #expect(!WindowClosing.quitsApp(closingMainWindow: true, showsStatusItem: true))
        #expect(!WindowClosing.quitsApp(closingMainWindow: false, showsStatusItem: false))
        #expect(!WindowClosing.quitsApp(closingMainWindow: false, showsStatusItem: true))
    }
}
