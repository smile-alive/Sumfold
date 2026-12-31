import AppKit
import SumfoldCore
import SumfoldLibrary
import SwiftUI

struct EditorView: NSViewRepresentable {
    let document: BillDocument
    let fontSize: Int
    let takesFocus: Bool
    let onError: (any Error) -> Void
    let onTotalIssueHeldChange: (Bool) -> Void
    let onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(document: document, onError: onError)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = EditorTextView()
        textView.interfaceLocale = context.environment.locale
        textView.fontSize = fontSize
        textView.takesFocusWhenShown = takesFocus
        textView.onTotalIssueHeldChange = onTotalIssueHeldChange
        textView.onFocusChange = onFocusChange
        textView.delegate = context.coordinator
        textView.onCompositionChange = { [weak coordinator = context.coordinator] in
            coordinator?.compositionDidChange()
        }
        textView.formatter = { [document] text, line in
            // 编辑后文档已同步重算；组字等情况下文本可能尚未同步，此时让整理自己计算。
            let evaluation = text.utf16.elementsEqual(document.text.utf16) ? document.evaluation : nil
            return BillFormatter.format(
                text, line: line, precision: document.precision, rates: document.rates, evaluation: evaluation)
        }
        document.commitComposition = { [weak textView] in textView?.commitComposition() }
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
        textView.interfaceLocale = context.environment.locale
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

        func textDidEndEditing(_ notification: Notification) {
            // 组字可能不发文本变化通知就结束了。只在这种情况补同步，免得盖掉刚从磁盘重载的文本。
            if document.isComposing, textView?.hasMarkedText() == false { sync() }
        }

        /// NSTextView 组字期间不发 `textDidChange`，由编辑区另行通知。
        func compositionDidChange() {
            // 没在组字时的普通输入已经走 `textDidChange`。
            if textView?.hasMarkedText() == true || document.isComposing { sync() }
        }

        @objc private func undoManagerDidChange(_ notification: Notification) {
            sync()
        }

        private func sync() {
            guard let textView else { return }
            // 修改文本属性会打断输入法组字，等提交后再同步。
            guard !textView.hasMarkedText() else {
                document.isComposing = true
                textView.compositionDidChange()
                return
            }
            document.edit(textView.string, onError: onError)
            // 放在 edit 之后：先解除的话，外部改动会在文字进文档前重载。
            document.isComposing = false
            textView.show(document.evaluation, afterEdit: true)
            shown = document.evaluation
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }
    }
}
