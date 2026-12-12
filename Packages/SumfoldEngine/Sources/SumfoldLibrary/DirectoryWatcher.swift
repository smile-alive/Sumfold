import CoreServices
import Foundation

/// 系统没能创建或启动 FSEvents 事件流，资料库在 app 外的变动不会自动出现。
public enum DirectoryWatcherError: Error, Hashable {
    case unavailable
}

/// 监视文件夹树的变动，不论来自 Finder、同步工具还是 Sumfold 自己（docs/prd.md 4）。
public enum DirectoryWatcher {
    /// `root` 下任何位置的一阵变动只产出一次。FSEvents 以 0.2 秒归并事件，stream 只保留最新的一个待处理元素，
    /// 所以还在重新扫描的消费者只会多收到一个元素，不会积压。元素不带路径，由消费者重新扫描。
    /// `root` 自己或它的上层文件夹被移走、改名或删除时也产出一次，消费者重新扫描时才会发现资料库没了。
    ///
    /// 返回前就开始监视；stream 终止时停止，取消迭代它的 task 即可。
    ///
    /// - Throws: 事件流创建或启动失败。静默返回一个永远不产出的 stream 会让界面一直停在旧内容上。
    public static func changes(of root: URL) throws(DirectoryWatcherError) -> AsyncStream<Void> {
        let (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let box = Unmanaged.passRetained(ContinuationBox(continuation))
        var context = FSEventStreamContext(
            version: 0, info: box.toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<ContinuationBox>.fromOpaque(info).takeUnretainedValue().continuation.yield()
        }
        let flags =
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot
        guard
            let stream = FSEventStreamCreate(
                nil, callback, &context, [root.path] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.2, FSEventStreamCreateFlags(flags))
        else {
            box.release()
            throw .unavailable
        }
        let queue = DispatchQueue(label: "app.sumfold.DirectoryWatcher")
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            // 没启动就不会有回调，可以直接在这里释放。
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            box.release()
            throw .unavailable
        }
        // 此后只在 stream 自己的 queue 上操作它，到那时不会再有回调在运行。
        nonisolated(unsafe) let unsafeStream = stream
        continuation.onTermination = { _ in
            queue.async {
                FSEventStreamStop(unsafeStream)
                FSEventStreamInvalidate(unsafeStream)
                FSEventStreamRelease(unsafeStream)
                box.release()
            }
        }
        return changes
    }
}

private final class ContinuationBox: Sendable {
    let continuation: AsyncStream<Void>.Continuation

    init(_ continuation: AsyncStream<Void>.Continuation) {
        self.continuation = continuation
    }
}
