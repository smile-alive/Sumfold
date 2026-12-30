import Foundation
import SumfoldLibrary

/// 没选过文件夹时用 app 的 Documents。容器路径会随安装变化，每次启动现取，不保存。
/// 自选文件夹保存为 security-scoped bookmark，访问期间要配对调用开始和结束。
struct LibraryRootStore {
    private static let bookmarkKey = "LibraryRootBookmark"
    private let defaults: UserDefaults
    /// 正在访问的自选文件夹。
    private(set) var scopedRoot: URL?

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isUsingAppFolder: Bool { scopedRoot == nil }

    mutating func restore() -> (root: URL?, warning: String?) {
        // 只来自启动参数，供 UI 测试使用独立的库，iOS 上没有地方写入这个键。
        if let path = defaults.string(forKey: "LibraryRootPath") {
            return (URL(filePath: path, directoryHint: .isDirectory), nil)
        }
        guard let bookmark = defaults.data(forKey: Self.bookmarkKey) else {
            return (.documentsDirectory, nil)
        }
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
            guard url.startAccessingSecurityScopedResource() else { throw LibraryRootError.noPermission }
            scopedRoot = url
            if isStale { defaults.set(try url.bookmarkData(), forKey: Self.bookmarkKey) }
            return (url, nil)
        } catch {
            // 文件夹被删或权限失效时退回 app 文件夹，并告诉用户原因。
            let warning = String(
                appLocalized:
                    "Couldn't open the selected folder. Using the default folder instead. \(error.localizedDescription)"
            )
            return (.documentsDirectory, warning)
        }
    }

    mutating func select(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else { throw LibraryRootError.noPermission }
        do {
            defaults.set(try url.bookmarkData(), forKey: Self.bookmarkKey)
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw error
        }
        scopedRoot?.stopAccessingSecurityScopedResource()
        scopedRoot = url
    }

    mutating func useAppFolder() {
        defaults.removeObject(forKey: Self.bookmarkKey)
        scopedRoot?.stopAccessingSecurityScopedResource()
        scopedRoot = nil
    }

    /// 文件夹移动后访问权限仍然有效。重新生成 bookmark，让下次启动能找到新位置。
    mutating func rootDidMove(to url: URL) {
        guard scopedRoot != nil else { return }
        scopedRoot = url
        if let bookmark = try? url.bookmarkData() {
            defaults.set(bookmark, forKey: Self.bookmarkKey)
        }
    }

    func changes(of root: URL) throws(DirectoryWatcherError) -> AsyncStream<URL> {
        FileCoordinationWatcher.changes(of: root)
    }
}

private struct LibraryRootError: LocalizedError {
    let errorDescription: String?

    @MainActor static var noPermission: Self {
        Self(errorDescription: String(appLocalized: "Sumfold doesn't have permission to open this folder."))
    }
}

extension LibraryModel {
    func useAppFolder() {
        Task {
            guard await saveDocument() else { return }
            // 换库后旧资料库的访问权限就释放了，等待删除的账单要先删掉。
            await commitPendingTrash()?.value
            rootStore.useAppFolder()
            open(.documentsDirectory)
        }
    }
}
