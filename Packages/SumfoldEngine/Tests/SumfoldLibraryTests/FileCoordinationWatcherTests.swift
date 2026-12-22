import Foundation
import SumfoldLibrary
import Testing

/// 文件协调会通知同一进程里的监听者，Mac 上即可验证 iOS 使用的监听方式。
/// 共享 NSFileCoordinator 的全局监听者列表，测试不能并行。
@Suite(.serialized)
struct FileCoordinationWatcherTests {
    @Test func reportsACoordinatedWriteUnderTheRoot() async throws {
        try await withTemporaryDirectory { root in
            let changes = FileCoordinationWatcher.changes(of: root)

            try coordinatedWrite(to: root.appending(path: "a.sumfold"))

            #expect(await firstURL(of: changes)?.standardizedFileURL == root.standardizedFileURL)
        }
    }

    @Test func reportsTheNewPathWhenTheRootMoves() async throws {
        try await withTemporaryDirectory { directory in
            let root = directory.appending(path: "Library")
            let moved = directory.appending(path: "Renamed")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let changes = FileCoordinationWatcher.changes(of: root)

            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            var moveError: (any Error)?
            coordinator.coordinate(
                writingItemAt: root, options: .forMoving, writingItemAt: moved, options: .forReplacing,
                error: &coordinationError
            ) { source, destination in
                do {
                    try FileManager.default.moveItem(at: source, to: destination)
                    coordinator.item(at: source, didMoveTo: destination)
                } catch {
                    moveError = error
                }
            }
            #expect(coordinationError == nil && moveError == nil)

            #expect(await firstURL(of: changes)?.standardizedFileURL == moved.standardizedFileURL)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func unregistersWhenTheConsumerIsCancelled() async throws {
        try await withTemporaryDirectory { root in
            let before = NSFileCoordinator.filePresenters.count
            let changes = FileCoordinationWatcher.changes(of: root)
            #expect(NSFileCoordinator.filePresenters.count == before + 1)
            let consumer = Task {
                for await _ in changes {}
            }

            consumer.cancel()
            await consumer.value

            #expect(NSFileCoordinator.filePresenters.count == before)
        }
    }

    /// 只有经过协调的访问才会让监听者让出文件。Mac 上不经协调的改动也会通知监听者，所以靠通知分辨不出两者。
    @Test(.timeLimit(.minutes(1)))
    func coordinatesReadSaveMoveAndTrash() async throws {
        try await withTemporaryDirectory { root in
            let bill = try Library.createBill(in: root, base: "a")
            let other = try Library.createBill(in: root, base: "b")
            let folder = try Library.createFolder(in: root, base: "Folder")
            let billAccess = AccessRecorder(url: bill)
            let otherAccess = AccessRecorder(url: other)
            NSFileCoordinator.addFilePresenter(billAccess)
            NSFileCoordinator.addFilePresenter(otherAccess)
            defer {
                NSFileCoordinator.removeFilePresenter(billAccess)
                NSFileCoordinator.removeFilePresenter(otherAccess)
            }

            _ = try Library.read(bill)
            #expect(billAccess.take() == [.read])

            try Library.save("1", to: bill)
            #expect(billAccess.take() == [.read, .write])

            // 内容没变时只比较，不进入写入协调，其他监听者不用让出文件。
            try Library.save("1", to: bill)
            #expect(billAccess.take() == [.read])

            _ = try Library.move(bill, into: folder)
            #expect(billAccess.take().contains(.write))

            let trashed = try Library.trash(other)
            defer { try? FileManager.default.removeItem(at: trashed) }
            #expect(otherAccess.take().contains(.delete))
        }
    }

    private func coordinatedWrite(to url: URL) throws {
        var coordinationError: NSError?
        var writeError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { url in
            do {
                try Data("1".utf8).write(to: url)
            } catch {
                writeError = error
            }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    private func firstURL(of changes: AsyncStream<URL>) async -> URL? {
        await withTaskGroup(of: URL?.self) { group in
            group.addTask {
                for await url in changes { return url }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            await group.waitForAll()
            return first
        }
    }
}
