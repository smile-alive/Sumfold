import SwiftUI
import UIKit

extension View {
    /// 输入法上屏后才更新 query，打拼音时列表不会短暂显示「未找到 fan」。
    func committedSearchable(_ query: Binding<String>, prompt: Text? = nil) -> some View {
        modifier(CommittedSearchable(query: query, prompt: prompt))
    }
}

private struct CommittedSearchable: ViewModifier {
    @Binding var query: String
    let prompt: Text?
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .searchable(text: $text, prompt: prompt)
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .onAppear { text = query }
            .onChange(of: text) {
                if !UIResponder.isComposingText { query = text }
            }
            // 只回写清空。回写其他值会用旧值盖掉刚敲的字。
            .onChange(of: query) {
                if query.isEmpty { text = "" }
            }
    }
}

extension UIResponder {
    private static weak var captured: UIResponder?

    static var current: UIResponder? {
        captured = nil
        UIApplication.shared.sendAction(#selector(captureFirstResponder), to: nil, from: nil, for: nil)
        defer { captured = nil }
        return captured
    }

    /// SwiftUI 不暴露输入法状态，只能从第一响应者读 markedTextRange。
    fileprivate static var isComposingText: Bool {
        (current as? UITextInput)?.markedTextRange != nil
    }

    @objc private func captureFirstResponder() {
        UIResponder.captured = self
    }
}
