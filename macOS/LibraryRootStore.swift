import Foundation
import SumfoldLibrary

/// Mac 版不在沙盒里，直接保存路径。启动参数 `-LibraryRootPath` 经 UserDefaults 参数域优先生效。
struct LibraryRootStore {
    private static let pathKey = "LibraryRootPath"

    /// 没选过文件夹时返回空，由欢迎界面引导选择。
    func restore() -> (root: URL?, warning: String?) {
        guard let path = UserDefaults.standard.string(forKey: Self.pathKey), !path.isEmpty else { return (nil, nil) }
        return (URL(filePath: path, directoryHint: .isDirectory), nil)
    }

    func select(_ url: URL) throws {
        UserDefaults.standard.set(url.path, forKey: Self.pathKey)
    }

    /// FSEvents 不报告根目录的新位置，Mac 上走不到这里。
    func rootDidMove(to url: URL) {
        UserDefaults.standard.set(url.path, forKey: Self.pathKey)
    }

    func changes(of root: URL) throws(DirectoryWatcherError) -> AsyncStream<URL> {
        try DirectoryWatcher.changes(of: root)
    }
}
