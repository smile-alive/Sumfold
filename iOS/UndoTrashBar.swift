import SumfoldLibrary
import SwiftUI

extension View {
    func undoTrashBar() -> some View {
        modifier(UndoTrashBar())
    }
}

private struct UndoTrashBar: ViewModifier {
    @Environment(LibraryModel.self) private var model
    @Environment(\.isSplitSidebar) private var isSplitSidebar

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
                        .padding(.vertical, 4)
                        .glassEffect(in: .capsule)
                        .padding(.horizontal)
                        // 分栏的左栏里，系统报的底部安全区比底栏的玻璃搜索框矮约 14pt，留 8 会贴上。
                        .padding(.bottom, isSplitSidebar ? 24 : 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .background(TrashUndoResponder(undoManager: model.trashUndoManager))
                    }
                }
                .animation(.default, value: model.pendingTrash?.id)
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
