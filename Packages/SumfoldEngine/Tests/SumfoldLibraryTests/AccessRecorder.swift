import Foundation
import Synchronization

/// 记录协调器让它让出文件的次数。协调器等它答复后才继续，所以调用返回时记录已经完整。
final class AccessRecorder: NSObject, NSFilePresenter, Sendable {
    enum Access: Equatable { case read, write, delete }

    private let url: Mutex<URL>
    private let accesses = Mutex<[Access]>([])
    let presentedItemOperationQueue = OperationQueue()

    init(url: URL) {
        self.url = Mutex(url)
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    var presentedItemURL: URL? { url.withLock { $0 } }

    /// 取出目前的记录并清空。
    func take() -> [Access] {
        accesses.withLock { accesses in
            defer { accesses = [] }
            return accesses
        }
    }

    private func record(_ access: Access) { accesses.withLock { $0.append(access) } }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        record(.read)
        reader(nil)
    }

    func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        record(.write)
        writer(nil)
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        record(.delete)
        completionHandler(nil)
    }

    func presentedItemDidMove(to newURL: URL) { url.withLock { $0 = newURL } }
}
