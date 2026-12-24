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
    @Environment(\.isSplit) private var isSplit
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @Environment(\.isSearching) private var isSearching
    @State private var isKeyboardOnScreen = false

    /// 都是实测值。
    private var bottomPadding: CGFloat {
        // 分栏的左栏里，系统报的底部安全区比底栏的玻璃搜索框矮约 14pt，留 8 会压上去。
        // 键盘弹出时搜索框浮在键盘上方，不算进安全区。
        if isSplit { return isKeyboardOnScreen && isSearching ? 64 : 24 }
        guard verticalEdge != nil else { return 8 }
        // 竖栏时伸进安全区，和竖栏里的新建键在同一行。搜索框占住这一行，又不算进安全区，所以让到它上面。
        return isSearching ? 64 : -10
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if let bill = model.pendingTrash {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark")
                            Text("Deleted \"\(bill.title)\"")
                                .lineLimit(1)
                            Spacer()
                            Button {
                                model.undoTrash()
                            } label: {
                                Text("Undo")
                                    .fontWeight(.semibold)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                        }
                        .padding(.leading, 20)
                        .padding(.trailing, 8)
                        .padding(.vertical, verticalEdge == nil ? 4 : 2)
                        .glassEffect(in: .capsule)
                        .horizontalPadding(beside: verticalEdge, otherwise: isSplit ? 20 : 16)
                        .padding(.bottom, bottomPadding)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .background(TrashUndoResponder(undoManager: model.trashUndoManager))
                    }
                }
                .animation(.default, value: model.pendingTrash?.id)
            }
            // 没有键盘时底部安全区只有底栏那么高，不到 100pt；有键盘时远超 150pt。
            .onGeometryChange(for: Bool.self) {
                $0.safeAreaInsets.bottom > 150
            } action: {
                isKeyboardOnScreen = $0
            }
    }
}

/// 系统只向第一响应者要摇一摇撤销用的 UndoManager。列表页平时没有第一响应者，
/// 所以提示条显示期间放一个隐形视图来当第一响应者。
private struct TrashUndoResponder: UIViewRepresentable {
    let undoManager: UndoManager

    func makeUIView(context: Context) -> ResponderView {
        let view = ResponderView()
        view.trashUndoManager = undoManager
        return view
    }

    func updateUIView(_ view: ResponderView, context: Context) {}

    final class ResponderView: UIView {
        var trashUndoManager: UndoManager?
        override var canBecomeFirstResponder: Bool { true }
        override var undoManager: UndoManager? { trashUndoManager }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // 已有第一响应者（例如正在输入的搜索框）时不获取焦点，否则键盘会收起。
            if window != nil, UIResponder.current == nil { becomeFirstResponder() }
        }
    }
}
