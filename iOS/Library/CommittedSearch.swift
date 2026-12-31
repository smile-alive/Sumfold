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
            // 组字中开合时，留下的拼音没有任何通知，所以补提交一次。
            .background(BottomBarRepair(onSearchMoved: commit))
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
    let onSearchMoved: () -> Void

    func makeUIView(context: Context) -> RepairView {
        let view = RepairView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: RepairView, context: Context) {
        view.onSearchMoved = onSearchMoved
    }

    final class RepairView: UIView {
        var onSearchMoved: (() -> Void)?
        /// 搜索中离开窗口时所在的导航控制器。推入账单页不换导航控制器，开合时才换。
        /// 只记标识：存引用会和页面互相持有，页面关掉后不释放。
        private var searchingNavigation: ObjectIdentifier?

        private var page: UIViewController? {
            sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            guard newWindow == nil else { return }
            let isSearching = page?.navigationItem.searchController?.isActive == true
            searchingNavigation = isSearching ? page?.navigationController.map(ObjectIdentifier.init) : nil
        }

        /// 换导航控制器或重新露出左栏时，页面都会重新进入窗口。
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // 等这一轮换完导航控制器再查。
            DispatchQueue.main.async { [weak self] in self?.repair() }
        }

        private func repair() {
            guard let page else { return }
            let search = page.navigationItem.searchController
            // 搜索条留在旧的导航栏里，搜索框和关闭键点了没反应。摘下来，系统会重新接上。
            if let searchBar = search?.searchBar, searchBar.superview != nil, searchBar.window == nil {
                searchBar.removeFromSuperview()
            }
            // 换导航控制器时系统先关掉搜索再重新打开。正在组字时它可能不重新打开，
            // 也可能让新的底栏停在隐藏状态，两种情况都看不到搜索框。
            if let searchingNavigation, searchingNavigation != page.navigationController.map(ObjectIdentifier.init) {
                page.navigationController?.setToolbarHidden(false, animated: false)
                if let search, !search.isActive {
                    search.isActive = true
                    search.searchBar.becomeFirstResponder()
                }
                onSearchMoved?()
            }
            searchingNavigation = nil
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
