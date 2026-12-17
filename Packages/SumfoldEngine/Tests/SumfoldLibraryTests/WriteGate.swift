import Foundation
import Synchronization

/// 让第一次协调写入停在写盘之前，测试可以在这期间编辑或重载；之后的写入直接放行。
final class WriteGate: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let state = Mutex<(isArmed: Bool, release: (@Sendable () -> Void)?)>((true, nil))
    private let blocked: AsyncStream<Void>
    private let blockedContinuation: AsyncStream<Void>.Continuation

    init(url: URL) {
        presentedItemURL = url
        (blocked, blockedContinuation) = AsyncStream.makeStream()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    func waitUntilBlocked() async {
        for await _ in blocked { return }
    }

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
        if holds { blockedContinuation.yield() } else { writer(nil) }
    }
}
