import Foundation
import SumfoldLibrary
import Testing

struct DownloadTests {
    /// 用一直不让出文件的监听者代替断网时一直等不到的下载。
    @Test func downloadThatNeverFinishesTimesOut() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("$1", to: url)
            let holder = ReadHolder(url: url)
            NSFileCoordinator.addFilePresenter(holder)
            defer { NSFileCoordinator.removeFilePresenter(holder) }

            await #expect(throws: LibraryError.notDownloaded) {
                try await Library.download(url, timeout: .milliseconds(200))
            }
        }
    }

    /// 回到前台会在主线程注销旧监听，卡住会让整个界面没有响应。
    @Test func watcherCanStopWhileADownloadIsPending() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("$1", to: url)
            let holder = ReadHolder(url: url)
            NSFileCoordinator.addFilePresenter(holder)
            defer { NSFileCoordinator.removeFilePresenter(holder) }
            let changes = FileCoordinationWatcher.changes(of: root)
            let watching = Task { for await _ in changes {} }
            let download = Task { try await Library.download(url, timeout: .seconds(3)) }
            try await Task.sleep(for: .milliseconds(300))

            let elapsed = ContinuousClock().measure { watching.cancel() }

            #expect(elapsed < .seconds(1))
            await #expect(throws: LibraryError.notDownloaded) { try await download.value }
        }
    }

    @Test func downloadReturnsForALocalFile() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("$1", to: url)

            try await Library.download(url)
        }
    }
}

private final class ReadHolder: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()

    init(url: URL) { presentedItemURL = url }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {}
}
