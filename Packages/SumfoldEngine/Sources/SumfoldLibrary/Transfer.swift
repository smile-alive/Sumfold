import Foundation

/// 逐项记录导入结果，单项失败不影响其余项目。
public struct ImportResult: Sendable {
    /// 成功项按来源顺序排列。
    public var imported: [URL] = []
    public var failures: [(source: URL, error: any Error)] = []
}

extension Library {
    /// 只接受资料库外的账单和文件夹。递归复制文件夹，重名时追加序号。
    public static func importItems(_ sources: [URL], into folder: URL, libraryRoot root: URL) -> ImportResult {
        var result = ImportResult()
        for source in sources {
            do {
                result.imported.append(try importItem(source, into: folder, libraryRoot: root))
            } catch {
                result.failures.append((source, error))
            }
        }
        return result
    }

    /// 返回副本的 URL。目标目录在资料库内时抛出 `LibraryError.exportIntoLibrary`。
    public static func export(_ url: URL, to folder: URL, libraryRoot root: URL) throws -> URL {
        if isInside(folder, root) { throw LibraryError.exportIntoLibrary }
        return try copyUnique(url, isFolder: try isFolder(url), into: folder)
    }

    private static func importItem(_ source: URL, into folder: URL, libraryRoot root: URL) throws -> URL {
        let name = source.lastPathComponent
        // 以点开头的项导入后不会出现在资料库中。
        if name.unicodeScalars.first == "." { throw LibraryError.invalidName(name) }
        if isInside(source, root) { throw LibraryError.alreadyInLibrary(name) }
        if isInside(folder, source) { throw LibraryError.copyIntoItself(name) }
        // 文件包（如 `.app`）在扫描时被跳过，按普通文件处理。
        let isPackage = try source.resolvingSymlinksInPath().resourceValues(forKeys: [.isPackageKey]).isPackage == true
        let isFolder = try isFolder(source) && !isPackage
        if !isFolder, source.pathExtension != billExtension { throw LibraryError.notABill(name) }
        return try copyUnique(source, isFolder: isFolder, into: folder)
    }

    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        url.resolvingSymlinksInPath().pathComponents.starts(with: folder.resolvingSymlinksInPath().pathComponents)
    }

    private static func isFolder(_ url: URL) throws -> Bool {
        try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
    }

    /// 扫描会跳过符号链接，因此复制链接指向的内容。
    /// 先复制到隐藏的临时路径，完成后再改名，避免扫描读到不完整的副本。
    private static func copyUnique(_ source: URL, isFolder: Bool, into folder: URL) throws -> URL {
        let real = source.resolvingSymlinksInPath()
        let temporary = folder.appending(path: ".\(source.lastPathComponent)-\(UUID().uuidString)")
        do {
            // 临时副本是隐藏项，没人监听，只协调读取来源。
            try Coordinated.read(real) { try FileManager.default.copyItem(at: $0, to: temporary) }
            // 文件夹名中的点不表示扩展名。
            return try createUnique(
                in: folder,
                base: isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent,
                pathExtension: isFolder ? nil : billExtension
            ) { destination in
                try Coordinated.move(temporary, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }
}
