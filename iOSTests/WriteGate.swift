import Foundation
import Synchronization

/// 让第一次协调写入停在写盘之前，之后的写入直接放行。和包测试里的同名类型作用一样。
nonisolated final class WriteGate: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let state = Mutex<(isArmed: Bool, release: (@Sendable () -> Void)?)>((true, nil))

    init(url: URL) {
        presentedItemURL = url
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    var isBlocking: Bool { state.withLock { $0.release != nil } }

    func release() {
        state.withLock { state in
            defer { state.release = nil }
            return state.release
        }?()
    }

    func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        let holds = state.withLock { state in
            guard state.isArmed else { return false }
            state.isArmed = false
            state.release = { writer(nil) }
            return true
        }
        if !holds { writer(nil) }
    }
}
