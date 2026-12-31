import SumfoldLibrary
import SwiftUI

extension View {
    func undoTrashBar() -> some View {
        modifier(UndoTrashBar())
    }
}

private struct UndoTrashBar: ViewModifier {
    @Environment(LibraryModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isSplit) private var isSplit
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @Environment(\.isSearching) private var isSearching

    /// iPhone Duo 搜索时，底部安全区不含搜索框，提示条放在底部会被盖住。
    private var isAtTop: Bool {
        isSearching && !UIDevice.isPad && (isSplit || verticalEdge != nil)
    }

    /// 都是实测值。
    private var bottomPadding: CGFloat {
        if UIDevice.isPad { return 8 }
        // 分栏的左栏里，系统报的底部安全区比底栏的玻璃搜索框矮约 14pt。
        if isSplit { return 30 }
        // 竖栏时伸进安全区，和竖栏里的新建键在同一行。
        return verticalEdge == nil ? 8 : -10
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top) { bar(edge: .top, isShown: isAtTop) }
            .safeAreaInset(edge: .bottom) { bar(edge: .bottom, isShown: !isAtTop) }
    }

    private func bar(edge: Edge, isShown: Bool) -> some View {
        VStack {
            if isShown, let bill = model.pendingTrash {
                HStack(spacing: 12) {
                    // 分栏的列表窄，大字号时把对勾的位置让给账单名。
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: "checkmark")
                    }
                    Text("Deleted \"\(bill.title)\"")
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        model.undoTrash()
                    } label: {
                        Text("Undo")
                            .fontWeight(.semibold)
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                            .contentShape(.rect)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, verticalEdge == nil ? 4 : 2)
                .wholePointHeight()
                .glassEffect(in: .rect(cornerRadius: 26))
                .horizontalPadding(beside: verticalEdge, otherwise: isSplit ? 20 : 16)
                .padding(.bottom, edge == .top ? 8 : bottomPadding)
                .transition(reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity))
                .background(TrashUndoResponder(model: model))
            }
        }
        .animation(.default, value: model.pendingTrash?.id)
        .animation(.default, value: isShown)
    }
}

/// 系统只向第一响应者要摇一摇撤销用的 UndoManager。列表页平时没有第一响应者，
/// 所以提示条显示期间放一个隐形视图来当第一响应者。
private struct TrashUndoResponder: UIViewRepresentable {
    let model: LibraryModel

    func makeUIView(context: Context) -> ResponderView {
        let view = ResponderView()
        view.model = model
        return view
    }

    func updateUIView(_ view: ResponderView, context: Context) {}

    final class ResponderView: UIView {
        var model: LibraryModel?
        override var canBecomeFirstResponder: Bool { true }
        override var undoManager: UndoManager? { model?.trashUndoManager }

        override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
            // 系统不通知撤销提醒何时关闭，只能看窗口上还有没有弹出的页面。
            if motion == .motionShake {
                model?.waitForUndoPrompt { [weak root = window?.rootViewController] in
                    root?.presentedViewController != nil
                }
            }
            super.motionEnded(motion, with: event)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // 别的第一响应者（例如正在输入的搜索框）不抢，否则键盘会收起。
            // 另一页撤销条的隐形视图要接管：返回上一页时它还是第一响应者，但已经不在屏幕上。
            let current = UIResponder.current
            if window != nil, current == nil || current is ResponderView { becomeFirstResponder() }
        }
    }
}
