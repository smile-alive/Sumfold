import Foundation

/// `Library.importItems` 的结果：每一项各自成败，一项失败不影响其他项。
public struct ImportResult: Sendable {
    /// 新建的账单和文件夹，顺序同传入的来源。
    public var imported: [URL] = []
    /// 没能导入的来源和原因。
    public var failures: [(source: URL, error: any Error)] = []
}

/// 导入导出就是复制：原样复制 `.sumfold` 文件或整个文件夹，不转换内容，效果和在 Finder 里拖进拖出一样。
extension Library {
    /// 把外部的账单文件或文件夹复制进 `folder`，重名时依次加 ` 2`、` 3`，规则同新建。
    ///
    /// - Parameters:
    ///   - folder: 资料库里的目标文件夹。
    ///   - root: 资料库根目录，用来拒绝已经在资料库里的来源。
    /// - Returns: 成功的新 URL 和失败的来源。文件只接受 `billExtension`，文件夹整个递归复制；以 `.` 开头的来源是隐藏项，
    ///   报 `LibraryError.invalidName`。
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

    /// 把资料库里的账单或文件夹复制到资料库外的 `folder`，重名时依次加 ` 2`、` 3`。
    ///
    /// - Returns: 副本的 URL。
    /// - Throws: `LibraryError.exportIntoLibrary`；复制失败时抛文件系统的错误。
    public static func export(_ url: URL, to folder: URL, libraryRoot root: URL) throws -> URL {
        // 目标在资料库里就等于复制了一份留在库里；目标在被导出的文件夹里时复制还会无限嵌套。
        if isInside(folder, root) { throw LibraryError.exportIntoLibrary }
        return try copyUnique(url, isFolder: try isFolder(url), into: folder)
    }

    private static func importItem(_ source: URL, into folder: URL, libraryRoot root: URL) throws -> URL {
        let name = source.lastPathComponent
        // 扫描跳过隐藏项，导入后列表里看不到它，在 app 里也删不掉；和 `rename` 一样拒绝以「.」开头的名字。
        if name.hasPrefix(".") { throw LibraryError.invalidName(name) }
        if isInside(source, root) { throw LibraryError.alreadyInLibrary(name) }
        if isInside(folder, source) { throw LibraryError.copyIntoItself(name) }
        let isFolder = try isFolder(source)
        if !isFolder, source.pathExtension != billExtension { throw LibraryError.notABill(name) }
        return try copyUnique(source, isFolder: isFolder, into: folder)
    }

    /// `url` 就是 `folder` 或在它里面。和 `move` 一样按解析符号链接后的路径判断。
    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        url.resolvingSymlinksInPath().pathComponents.starts(with: folder.resolvingSymlinksInPath().pathComponents)
    }

    /// 符号链接按它指向的项判断。
    private static func isFolder(_ url: URL) throws -> Bool {
        try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
    }

    /// 复制符号链接指向的内容，而不是链接本身：资料库的扫描会跳过链接，复制过去的链接会成为看不见的死项。
    ///
    /// 先复制到同一文件夹里以 `.` 开头的临时名，成功后再改成最终名：复制到一半失败时删掉临时副本，目标里不会留下半个文件夹；
    /// 复制期间扫描也会跳过这个隐藏项。
    private static func copyUnique(_ source: URL, isFolder: Bool, into folder: URL) throws -> URL {
        let real = source.resolvingSymlinksInPath()
        let temporary = folder.appending(path: ".\(source.lastPathComponent)-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: real, to: temporary)
            // 文件夹名里可能带点（如「旅行.2026」），不能当扩展名拆开。
            return try createUnique(
                in: folder,
                base: isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent,
                pathExtension: isFolder ? nil : billExtension
            ) { destination in
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }
}
