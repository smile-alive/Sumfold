import CoreServices
import Foundation

public enum DirectoryWatcherError: Error, Hashable {
    case unavailable
}

public enum DirectoryWatcher {
    /// 返回前开始监听。目录树或根路径变化时，调用方需重新扫描。
    /// 扫描期间只保留最新通知。取消迭代任务即可停止监听。
    /// 无法创建或启动事件流时抛错。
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
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            box.release()
            throw .unavailable
        }
        // 在事件队列上释放资源，确保最后一个回调已经结束。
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
