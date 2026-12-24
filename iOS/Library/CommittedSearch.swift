import SwiftUI
import UIKit

extension View {
    /// 输入法上屏后才更新 query，打拼音时列表不会短暂显示「未找到 fan」。
    /// focusRequest 变为 true 时激活搜索框，供菜单栏的「搜索」使用。
    func committedSearchable(
        _ query: Binding<String>, prompt: Text? = nil, focusRequest: Binding<Bool> = .constant(false)
    ) -> some View {
        modifier(CommittedSearchable(query: query, prompt: prompt, isFocusRequested: focusRequest))
    }
}

private struct CommittedSearchable: ViewModifier {
    @Binding var query: String
    let prompt: Text?
    @Binding var isFocusRequested: Bool
    @State private var text = ""
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .background(BottomBarRepair())
            .searchable(text: $text, prompt: prompt)
            .searchFocused($isFocused)
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .onChange(of: isFocusRequested, initial: true) {
                guard isFocusRequested else { return }
                isFocused = true
                isFocusRequested = false
            }
            .onAppear { text = query }
            .onChange(of: text, commit)
            // 拼音按原样上屏时 text 不变，onChange 不会触发。
            // 几个页面共用一个 query，别的输入框的通知不能让没在搜索的页面写入旧值。
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { _ in
                if isFocused { commit() }
            }
            // 只回写清空。回写其他值会用旧值盖掉刚敲的字。
            .onChange(of: query) {
                if query.isEmpty { text = "" }
            }
    }

    private func commit() {
        if !UIResponder.isComposingText { query = text }
    }
}

/// 开合 iPhone Duo 时系统会换导航控制器，底栏和搜索条有时没接到新的上面，这里补上。
private struct BottomBarRepair: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = RepairView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}

    private final class RepairView: UIView {
        /// 换导航控制器或重新露出左栏时，页面都会重新进入窗口。
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // 等这一轮换完导航控制器再查。
            DispatchQueue.main.async { [weak self] in self?.repair() }
        }

        private func repair() {
            let page = sequence(first: self as UIResponder, next: \.next)
                .lazy.compactMap { $0 as? UIViewController }.first
            guard let page else { return }
            // 搜索条留在旧的导航栏里，搜索框和关闭键点了没反应。摘下来，系统会重新接上。
            if let searchBar = page.navigationItem.searchController?.searchBar,
                searchBar.superview != nil, searchBar.window == nil
            {
                searchBar.removeFromSuperview()
            }
            // 展开后，左栏的底栏停在隐藏状态。
            if page.splitViewController?.isCollapsed == false {
                page.navigationController?.setToolbarHidden(false, animated: false)
            }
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
