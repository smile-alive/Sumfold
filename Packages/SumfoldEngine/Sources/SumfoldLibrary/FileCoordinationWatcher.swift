import Foundation
import Synchronization

/// 用文件协调监听目录。只能收到经协调的改动，例如「文件」App 和 iCloud 同步产生的改动。
/// 其他进程不经协调直接写盘时收不到通知，调用方需要在回到前台等时机自己重新扫描。
public enum FileCoordinationWatcher {
    /// 返回前开始监听。每次通知都给出根目录的当前路径，根目录被移动或改名后就是新路径。
    /// 扫描期间只保留最新通知。取消迭代任务即可注销监听。
    /// iOS 进入后台前必须注销。带着文件监听进入后台时，其他进程协调访问可能死锁，系统会因此终止 app。
    public static func changes(of root: URL) -> AsyncStream<URL> {
        let (changes, continuation) = AsyncStream.makeStream(of: URL.self, bufferingPolicy: .bufferingNewest(1))
        let presenter = DirectoryPresenter(url: root, continuation: continuation)
        NSFileCoordinator.addFilePresenter(presenter)
        continuation.onTermination = { _ in NSFileCoordinator.removeFilePresenter(presenter) }
        return changes
    }
}

private final class DirectoryPresenter: NSObject, NSFilePresenter, Sendable {
    private let url: Mutex<URL>
    private let continuation: AsyncStream<URL>.Continuation
    let presentedItemOperationQueue = OperationQueue()

    init(url: URL, continuation: AsyncStream<URL>.Continuation) {
        self.url = Mutex(url)
        self.continuation = continuation
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    var presentedItemURL: URL? { url.withLock { $0 } }

    private func report() { continuation.yield(url.withLock { $0 }) }

    /// 文件协调要求监听者自己更新路径，否则后续通知会对不上。
    func presentedItemDidMove(to newURL: URL) {
        url.withLock { $0 = newURL }
        report()
    }

    func presentedItemDidChange() { report() }
    func presentedSubitemDidAppear(at url: URL) { report() }
    func presentedSubitemDidChange(at url: URL) { report() }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { report() }

    func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping @Sendable ((any Error)?) -> Void)
    {
        report()
        completionHandler(nil)
    }
}
