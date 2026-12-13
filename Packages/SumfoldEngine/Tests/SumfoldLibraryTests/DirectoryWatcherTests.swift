import Foundation
import SumfoldLibrary
import Testing

struct DirectoryWatcherTests {
    @Test func reportsAFileWrittenUnderTheRoot() async throws {
        try await withTemporaryDirectory { root in
            let folder = root.appending(path: "Trip")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            // 等创建目录的事件送达，避免把它误当成后续写入事件。
            try await Task.sleep(for: .seconds(1))
            let changes = try DirectoryWatcher.changes(of: root)

            try Data("1".utf8).write(to: folder.appending(path: "a.sumfold"))

            #expect(await firstChange(of: changes))
        }
    }

    /// 只有 WatchRoot 才会报告上级目录被移走的事件。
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
