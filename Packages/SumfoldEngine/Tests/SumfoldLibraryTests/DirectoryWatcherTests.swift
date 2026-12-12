import Foundation
import SumfoldLibrary
import Testing

struct DirectoryWatcherTests {
    @Test func reportsAFileWrittenUnderTheRoot() async throws {
        try await withTemporaryDirectory { root in
            let folder = root.appending(path: "Trip")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            // 刚创建目录的事件还在路上，会在 stream 启动后才到达，没有写入测试也会通过。
            // 实测空等一秒后不再有事件。
            try await Task.sleep(for: .seconds(1))
            let changes = try DirectoryWatcher.changes(of: root)

            try Data("1".utf8).write(to: folder.appending(path: "a.sumfold"))

            #expect(await firstChange(of: changes))
        }
    }

    /// 资料库所在的上层文件夹被移走后，消费者也要收到一次变动，重新扫描时才会发现资料库没了。
    /// 移走根目录自己时文件事件就会报告，上层的变动只有 `WatchRoot` 才会报告。
    @Test func reportsAnAncestorOfTheRootBeingMovedAway() async throws {
        try await withTemporaryDirectory { directory in
            let parent = directory.appending(path: "iCloud")
            let root = parent.appending(path: "Library")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try await Task.sleep(for: .seconds(1))
            let changes = try DirectoryWatcher.changes(of: root)

            try FileManager.default.moveItem(at: parent, to: directory.appending(path: "Moved"))

            #expect(await firstChange(of: changes))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func terminatesWhenTheConsumerIsCancelled() async throws {
        try await withTemporaryDirectory { root in
            let changes = try DirectoryWatcher.changes(of: root)
            let consumer = Task {
                for await _ in changes {}
            }

            consumer.cancel()
            await consumer.value

            var iterator = changes.makeAsyncIterator()
            #expect(await iterator.next() == nil)
        }
    }

    /// 两秒内是否收到变动。
    private func firstChange(of changes: AsyncStream<Void>) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in changes { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            await group.waitForAll()
            return first
        }
    }
}
