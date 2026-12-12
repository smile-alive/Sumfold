import Foundation
import SumfoldEngine

public enum LibraryError: Error, Hashable {
    /// 名称为空、含 `/` 或 `:`，或以 `.` 开头（资料库会把这样的项当隐藏项）。
    case invalidName(String)
    /// 文件夹不能移进自己或自己的子孙文件夹。
    case moveIntoItself
    /// 导入的文件不是 `.sumfold` 账单。载荷是文件名。
    case notABill(String)
    /// 导入的项已经在资料库里。载荷是名称。
    case alreadyInLibrary(String)
    /// 导入的文件夹包含目标文件夹，复制会没完没了。载荷是名称。
    case copyIntoItself(String)
    /// 导出的目标文件夹在资料库里，导出要放到资料库外。
    case exportIntoLibrary
}

extension Library {
    /// 新建空账单 `<base>.sumfold`，重名时依次用 `<base> 2`、`<base> 3`。
    ///
    /// - Parameter base: 界面本地化后的「未命名」，包里不写用户看得到的文字。
    public static func createBill(in folder: URL, base: String) throws -> URL {
        try createUnique(in: folder, base: base, pathExtension: billExtension) { url in
            try Data().write(to: url, options: .withoutOverwriting)
        }
    }

    /// 新建文件夹 `<base>`，重名时依次用 `<base> 2`、`<base> 3`。
    ///
    /// - Parameter base: 界面本地化后的「未命名文件夹」。
    public static func createFolder(in folder: URL, base: String) throws -> URL {
        try createUnique(in: folder, base: base, pathExtension: nil) { url in
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }
    }

    /// 逐个尝试候选名，由创建调用自己发现重名，所以检查和创建之间冒出来的同名文件不会被覆盖。
    static func createUnique(
        in folder: URL, base: String, pathExtension: String?, create: (URL) throws -> Void
    ) throws -> URL {
        for number in 1... {
            var url = folder.appending(path: number == 1 ? base : "\(base) \(number)")
            if let pathExtension { url.appendPathExtension(pathExtension) }
            do {
                try create(url)
                return url
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        preconditionFailure("unreachable: the loop above has no upper bound")
    }

    /// 原地重命名文件夹。账单没有手动重命名，文件名跟着首行标题走，见 `renameToTitle(_:title:)`。
    ///
    /// - Throws: `LibraryError.invalidName`；已有同名项时抛文件系统的错误。
    public static func rename(_ folder: URL, to name: String) throws -> URL {
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else {
            throw LibraryError.invalidName(name)
        }
        return try moveItem(folder, to: folder.deletingLastPathComponent().appending(path: name))
    }

    /// 文件名跟着首行标题走：把账单改名为 `<标题>.sumfold`，同一文件夹里重名时依次加 ` 2`、` 3`。
    /// 自己当前占用的名字算空闲，所以算出来就是当前名字时什么都不做。改名后把所在文件夹 `.sumfold-order`
    /// 里的旧文件名换成新的，手动排序不变。
    ///
    /// - Parameter title: 账单标题，即引擎从首行取出的标题。清洗规则见 `fileName(fromTitle:)`。
    /// - Returns: 改名后的 URL；标题清洗后为空或不用改名时就是 `url`。
    /// - Throws: 文件系统的错误，此时文件名没变。
    public static func renameToTitle(_ url: URL, title: String) throws -> URL {
        let name = fileName(fromTitle: title)
        guard !name.isEmpty else { return url }
        let folder = url.deletingLastPathComponent()
        let renamed = try createUnique(in: folder, base: name, pathExtension: billExtension) { candidate in
            guard candidate.lastPathComponent != url.lastPathComponent else { return }
            try FileManager.default.moveItem(at: url, to: candidate)
        }
        guard renamed.lastPathComponent != url.lastPathComponent else { return url }
        var order = manualOrder(in: folder)
        if let index = order.firstIndex(of: url.lastPathComponent) {
            order[index] = renamed.lastPathComponent
            // 文件已经改好名，顺序文件写不进去只会让这张账单在手动排序里排到最后；这时抛错，调用方会以为
            // 文件还在旧路径上，下一次保存就写不到它了。
            try? saveManualOrder(order, in: folder)
        }
        return renamed
    }

    /// 标题变成文件名（不含扩展名）：`/` 和 `:` 换成 `-`，去掉首尾空白和开头的 `.`（资料库会跳过隐藏文件），
    /// 最长 80 个字符。
    ///
    /// shortcut: 按字符数截断，80 个由多个码点组成的 emoji 可能超过 APFS 255 字节的文件名上限，此时改名失败、
    /// 文件名保持不变；真遇到这种标题再改成按 UTF-8 字节数截断。
    public static func fileName(fromTitle title: String) -> String {
        let replaced = String(title.map { $0 == "/" || $0 == ":" ? "-" : $0 })
        let name = replaced.drop { $0 == "." || $0.isWhitespace }
        return String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    /// `path` 在 `old` 改名或移动成 `new` 之后的路径：就是 `old` 时为 `new`，在 `old` 里面时换掉这段前缀，
    /// 和 `old` 无关时为 nil。绝对路径和相对资料库根目录的路径都适用。
    public static func relocatedPath(_ path: String, from old: String, to new: String) -> String? {
        if path == old { return new }
        guard path.hasPrefix(old + "/") else { return nil }
        return new + path.dropFirst(old.count)
    }

    /// - Throws: `LibraryError.moveIntoItself`；`folder` 里已有同名项时抛文件系统的错误。
    public static func move(_ url: URL, into folder: URL) throws -> URL {
        let source = url.resolvingSymlinksInPath().pathComponents
        if folder.resolvingSymlinksInPath().pathComponents.starts(with: source) {
            throw LibraryError.moveIntoItself
        }
        return try moveItem(url, to: folder.appending(path: url.lastPathComponent))
    }

    /// 「移动到」的候选：`tree` 和它下面的全部文件夹，去掉 `item` 自己和它的子孙。判断方式和 `move` 相同，
    /// 所以列出来的都不会被它拒绝。
    public static func moveDestinations(for item: URL, in tree: Folder) -> [Folder] {
        let source = item.resolvingSymlinksInPath().pathComponents
        guard !tree.url.resolvingSymlinksInPath().pathComponents.starts(with: source) else { return [] }
        return [tree] + tree.folders.flatMap { moveDestinations(for: item, in: $0) }
    }

    /// 侧栏选中 `selected` 时，`folder` 里的账单是否出现在账单列表里：选中「全部账单」（nil）时都出现，
    /// 选中文件夹时出现它自己和子孙文件夹里的账单。
    public static func listShowsBills(in folder: URL, whenSelected selected: URL?) -> Bool {
        guard let selected else { return true }
        return folder.path == selected.path || folder.path.hasPrefix(selected.path + "/")
    }

    /// `folder` 就是 `item` 当前所在的文件夹，移过去什么都不会发生，「移动到」里把它置灰。
    public static func isCurrentFolder(_ folder: URL, of item: URL) -> Bool {
        item.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
            == folder.resolvingSymlinksInPath().pathComponents
    }

    private static func moveItem(_ url: URL, to destination: URL) throws -> URL {
        // 改成原名或移进当前文件夹视为无操作，不算重名冲突。
        guard destination.standardizedFileURL != url.standardizedFileURL else { return url }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// 资料库从不永久删除，只移进废纸篓（docs/prd.md 4）。
    ///
    /// - Returns: 该项在废纸篓里的 URL。
    public static func trash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let resulting else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
        return resulting as URL
    }

    /// 读账单的唯一入口，编辑器和扫描共用：UTF-8 解码后由引擎统一换行和空格。
    ///
    /// - Throws: 文件读不出来，或不是 UTF-8。
    public static func read(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSURLErrorKey: url])
        }
        return BillText.editorText(text)
    }

    /// 以 UTF-8 原子写入 `text`，崩溃也不会留下写了一半的账单。文件内容已经完全相同时跳过写入，
    /// 所以保存没变的文字不会动文件，也不会惊动 watcher。
    @discardableResult
    public static func save(_ text: String, to url: URL) throws -> URL {
        let data = Data(text.utf8)
        if (try? Data(contentsOf: url)) == data { return url }
        let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
        try data.write(to: url, options: .atomic)
        // 原子写入换成了新文件，创建时间会变成现在，「创建时间」排序就乱了（docs/prd.md 3.3）。文字已经写好，
        // 改不回创建时间不算保存失败，所以不抛错。
        if let created {
            try? FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path)
        }
        return url
    }
}
