import SumfoldCore
import SumfoldLibrary
import SwiftUI
import Testing
import UIKit

@testable import Sumfold

/// 把真正的 `EditorView` 放进宿主 app 的窗口，组字走系统的 `setMarkedText`。
/// 几个测试抢同一个第一响应者，所以串行。
@Suite(.serialized)
struct EditorTests {
    private static let initial = "# a\n10 "

    enum BarKey: CaseIterable {
        case token, header, parentheses
    }

    @Test(arguments: BarKey.allCases) func barKeysDuringCompositionKeepTheText(_ key: BarKey) async throws {
        try await withEditor { editor in
            editor.compose("zhi")

            let expected: String
            switch key {
            case .token:
                editor.controller.insert("+", spaced: true)
                expected = "# a\n10 zhi + "
            case .header:
                editor.controller.insertHeader()
                expected = "# a\n# 10 zhi"
            case .parentheses:
                editor.controller.insertParentheses()
                expected = "# a\n10 zhi()"
            }

            try editor.expectCommitted(expected)
        }
    }

    @Test func leavingParenthesesDuringCompositionKeepsTheText() async throws {
        try await withEditor(text: "# a\n(1 )") { editor in
            editor.textView.selectedRange.location -= 1
            editor.compose("zhi")

            editor.controller.insertParentheses()

            try editor.expectCommitted("# a\n(1 zhi)")
            #expect(editor.textView.selectedRange == NSRange(location: editor.textView.textStorage.length, length: 0))
        }
    }

    @Test func fontSizeChangedDuringCompositionAppliesAfterCommit() async throws {
        try await withEditor { editor in
            let before = try #require(editor.pointSizes.first)
            editor.compose("zhi")

            editor.defaults.set(EditorFontSize.range.upperBound, forKey: EditorFontSize.storageKey)
            try await waitUntil { editor.textView.baseFontSize == EditorFontSize.range.upperBound }

            #expect(editor.textView.markedTextRange != nil)
            #expect(editor.textView.textStorage.string == Self.initial + "zhi")
            #expect(editor.pointSizes == [before])

            editor.textView.insertText("之")

            try editor.expectCommitted(Self.initial + "之")
            #expect(editor.pointSizes.count == 1)
            #expect(try #require(editor.pointSizes.first) > before)
        }
    }

    @Test func outsideChangesLoadAfterACancelledComposition() async throws {
        try await withEditor { editor in
            editor.compose("zhi")
            try await editor.changeFileOutside("# a\n99")
            #expect(editor.textView.markedTextRange != nil)
            #expect(editor.textView.textStorage.string == Self.initial + "zhi")

            editor.textView.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            editor.textView.unmarkText()

            try await waitUntil { editor.textView.textStorage.string == "# a\n99" }
            #expect(editor.document.text == "# a\n99")
            #expect(!editor.document.isComposing)
        }
    }

    @Test func aCommittedCompositionWinsOverOutsideChanges() async throws {
        try await withEditor { editor in
            editor.compose("zhi")
            try await editor.changeFileOutside("# a\n99")
            #expect(editor.textView.markedTextRange != nil)
            #expect(editor.textView.textStorage.string == Self.initial + "zhi")

            editor.textView.insertText("之")

            try await waitUntil { !editor.document.hasUnsavedEdits }
            try editor.expectCommitted(Self.initial + "之")
            #expect(try String(contentsOf: editor.document.url, encoding: .utf8) == Self.initial + "之")
        }
    }

    private struct Editor {
        let document: BillDocument
        let controller: EditorController
        let textView: EditorTextView
        let defaults: UserDefaults

        var pointSizes: Set<CGFloat> {
            var sizes: Set<CGFloat> = []
            let storage = textView.textStorage
            storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                if let font = value as? UIFont { sizes.insert(font.pointSize) }
            }
            return sizes
        }

        func compose(_ marked: String) {
            textView.setMarkedText(marked, selectedRange: NSRange(location: marked.utf16.count, length: 0))
            #expect(textView.markedTextRange != nil)
        }

        func changeFileOutside(_ text: String) async throws {
            try Data(text.utf8).write(to: document.url)
            try await document.reloadFromDisk()
        }

        func expectCommitted(_ text: String) throws {
            #expect(textView.markedTextRange == nil)
            #expect(textView.textStorage.string == text)
            #expect(document.text == text)
            #expect(!document.isComposing)
        }
    }

    private func withEditor(text: String = initial, _ body: (Editor) async throws -> Void) async throws {
        let folder = URL.temporaryDirectory.appending(path: "EditorTests-\(UUID().uuidString)")
        let suite = folder.lastPathComponent
        let defaults = try #require(UserDefaults(suiteName: suite))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appending(path: "a.sumfold")
        try Data(text.utf8).write(to: url)
        let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
        let controller = EditorController()
        let view = EditorView(
            document: document, controller: controller, takesFocus: false, sideInsets: .zero,
            onError: { Issue.record($0) })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view.defaultAppStorage(defaults))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await waitUntil { controller.textView?.window != nil }
        let textView = try #require(controller.textView)
        try #require(textView.becomeFirstResponder())
        textView.selectedRange = NSRange(location: textView.textStorage.length, length: 0)
        try await body(Editor(document: document, controller: controller, textView: textView, defaults: defaults))
        textView.resignFirstResponder()
        // 赶在删临时目录前写完，否则自动保存会在测试结束后报错。
        try await document.save()
    }
}

func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(condition(), sourceLocation: sourceLocation)
}
