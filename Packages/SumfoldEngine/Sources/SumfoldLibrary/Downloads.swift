import Foundation

extension Library {
    /// 内容还在云端，本机只有名称、日期和大小。直接读取会等到下载完，断网时可能一直不返回。
    static func isDataless(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    public static func download(_ urls: [URL]) async {
        await withTaskGroup { group in
            for url in urls {
                group.addTask { try? await download(url) }
            }
        }
    }

    /// 协调读取会触发下载，对 iCloud 云盘和其他网盘都有效。
    package static func download(_ url: URL, timeout: Duration = .seconds(5)) async throws {
        // 没有标记 Sendable，但 `cancel` 就是给别的线程调用的。
        nonisolated(unsafe) let coordinator = NSFileCoordinator()
        let deadline = Task {
            try await Task.sleep(for: timeout)
            coordinator.cancel()
        }
        defer { deadline.cancel() }
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                coordinator.coordinate(with: [.readingIntent(with: url)], queue: downloadQueue) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
        } catch CocoaError.userCancelled {
            throw LibraryError.notDownloaded
        }
    }

    private static let downloadQueue = OperationQueue()
}
