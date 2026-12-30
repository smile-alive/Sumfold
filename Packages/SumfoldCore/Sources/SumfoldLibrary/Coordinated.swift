import Foundation

/// 资料库可能放在 iCloud Drive 等同步目录里，所以读写要经过文件协调。
/// 同步程序正在写同一个文件时，协调会先等它写完。还在云端的文件会先下载。我们的改动也会通知其他监听者。
/// 闭包里必须用传入的 URL 读写，且不能再发起协调，因为同一线程嵌套协调可能死锁。
enum Coordinated {
    static func read<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var result: Result<T, any Error>?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        return try finish(result, coordinationError)
    }

    static func write<T>(
        _ url: URL, options: NSFileCoordinator.WritingOptions = [], _ body: (URL) throws -> T
    ) throws -> T {
        var result: Result<T, any Error>?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        return try finish(result, coordinationError)
    }

    /// 移动后告诉协调器新位置，监听者才能更新路径。
    static func move(_ source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var result: Result<Void, any Error>?
        var coordinationError: NSError?
        coordinator.coordinate(
            writingItemAt: source, options: .forMoving, writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { source, destination in
            result = Result {
                try FileManager.default.moveItem(at: source, to: destination)
                coordinator.item(at: source, didMoveTo: destination)
            }
        }
        try finish(result, coordinationError)
    }

    /// 闭包抛出的错误原样抛出，调用方要靠它判断重名等情况。
    @discardableResult
    private static func finish<T>(_ result: Result<T, any Error>?, _ coordinationError: NSError?) throws -> T {
        if let coordinationError { throw coordinationError }
        guard let result else { preconditionFailure("NSFileCoordinator returned without running the accessor.") }
        return try result.get()
    }
}
