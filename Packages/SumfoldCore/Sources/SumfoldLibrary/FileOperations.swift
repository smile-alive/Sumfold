import Foundation
import SumfoldCore
import UniformTypeIdentifiers

public enum LibraryError: Error, Hashable {
    /// 以点开头的名称会让资料库跳过该项。
    case invalidName(String)
    case moveIntoItself
    case notABill(String)
    case alreadyInLibrary(String)
    case copyIntoItself(String)
    case exportIntoLibrary
    case notDownloaded
    case fileMissing
}

extension Library {
    /// `base` 由界面本地化。重名时从 2 开始追加序号。
    public static func createBill(in folder: URL, base: String) throws -> URL {
        try createUnique(in: folder, base: base, pathExtension: billExtension) { url in
            try Coordinated.write(url) { try Data().write(to: $0, options: .withoutOverwriting) }
        }
    }

    /// `base` 是用户输入的名称。重名时从 2 开始追加序号。
    public static func createFolder(in folder: URL, base: String) throws -> URL {
        try validateFolderName(base)
        return try createUnique(in: folder, base: base, pathExtension: nil) { url in
            try Coordinated.write(url) {
                try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: false)
            }
        }
    }

    /// 由创建操作检测重名，避免先检查再创建时覆盖并发写入的文件。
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
        preconditionFailure("The unbounded loop above cannot exit without returning or throwing.")
    }

    /// 文件夹重名时抛错，不自动追加序号。
    public static func rename(_ folder: URL, to name: String) throws -> URL {
        try validateFolderName(name)
        return try moveItem(folder, to: folder.deletingLastPathComponent().appending(path: name))
    }

    /// 按 Unicode 标量检查。句点或斜杠后跟组合符时，按字符比较会漏掉它们。
    /// 扩展名属于文件包（如 `.app`）的文件夹会被扫描跳过，建好也看不到。
    private static func validateFolderName(_ name: String) throws {
        let scalars = name.unicodeScalars
        let isPackage =
            UTType(filenameExtension: (name as NSString).pathExtension, conformingTo: .directory)?
            .conforms(to: .package) ?? false
        guard !scalars.isEmpty, scalars.first != ".", !scalars.contains("/"), !scalars.contains(":"), !isPackage
        else {
            throw LibraryError.invalidName(name)
        }
    }

    /// 标题清洗后为空或与当前文件名相同时返回原路径。与其他文件重名时追加序号。
    public static func renameToTitle(_ url: URL, title: String) throws -> URL {
        let name = fileName(fromTitle: title)
        guard !name.isEmpty else { return url }
        let folder = url.deletingLastPathComponent()
        let renamed = try createUnique(in: folder, base: name, pathExtension: billExtension) { candidate in
            guard candidate.lastPathComponent != url.lastPathComponent else { return }
            try Coordinated.move(url, to: candidate)
        }
        return renamed.lastPathComponent == url.lastPathComponent ? url : renamed
    }

    /// 去掉开头的点，避免生成隐藏文件。80 个字符仍可能超出文件名长度限制。
    /// 若长标题导致改名失败，改按 UTF-8 字节数截断。
    public static func fileName(fromTitle title: String) -> String {
        let replaced = String(title.map { $0 == "/" || $0 == ":" ? "-" : $0 })
        let name = replaced.drop { $0 == "." || $0.isWhitespace }
        return String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    /// 只替换 `old` 本身或其子路径的前缀，无关路径返回 nil。
    public static func relocatedPath(_ path: String, from old: String, to new: String) -> String? {
        if path == old { return new }
        guard path.hasPrefix(old + "/") else { return nil }
        return new + path.dropFirst(old.count)
    }

    public static func move(_ url: URL, into folder: URL) throws -> URL {
        let source = url.resolvingSymlinksInPath().pathComponents
        if folder.resolvingSymlinksInPath().pathComponents.starts(with: source) {
            throw LibraryError.moveIntoItself
        }
        return try moveItem(url, to: folder.appending(path: url.lastPathComponent))
    }

    /// 候选目录包含根目录，但排除待移动项及其子目录。
    public static func moveDestinations(for item: URL, in tree: Folder) -> [Folder] {
        let source = item.resolvingSymlinksInPath().pathComponents
        guard !tree.url.resolvingSymlinksInPath().pathComponents.starts(with: source) else { return [] }
        return [tree] + tree.folders.flatMap { moveDestinations(for: item, in: $0) }
    }

    /// `selected` 为 nil 表示全部账单。选中文件夹时只显示直属账单。
    public static func listShowsBills(in folder: URL, whenSelected selected: URL?) -> Bool {
        guard let selected else { return true }
        return folder.standardizedFileURL.path == selected.standardizedFileURL.path
    }

    public static func isCurrentFolder(_ folder: URL, of item: URL) -> Bool {
        item.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
            == folder.resolvingSymlinksInPath().pathComponents
    }

    private static func moveItem(_ url: URL, to destination: URL) throws -> URL {
        guard destination.standardizedFileURL != url.standardizedFileURL else { return url }
        try Coordinated.move(url, to: destination)
        return destination
    }

    public static func trash(_ url: URL) throws -> URL {
        func moveToTrash(_ url: URL) throws -> NSURL? {
            var resulting: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
            return resulting
        }
        #if os(iOS)
            // iOS 的 trashItem 会在另一个队列里协调同一文件。外面再协调一次，两边会互相等待，永久卡住。
            let resulting = try moveToTrash(url)
        #else
            let resulting = try Coordinated.write(url, options: .forDeleting, moveToTrash)
        #endif
        guard let resulting else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
        return resulting as URL
    }

    /// 按 UTF-8 读取并统一换行和空格。无效编码会抛错。
    public static func read(_ url: URL) throws -> String {
        try decode(Coordinated.read(url) { try Data(contentsOf: $0) }, from: url)
    }

    static func decode(_ data: Data, from url: URL) throws -> String {
        guard let text = String(validating: data, as: UTF8.self) else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSURLErrorKey: url])
        }
        return BillText.editorText(text)
    }

    /// 以 UTF-8 原子写入。字节相同时跳过写入，避免触发目录监听。
    @discardableResult
    public static func save(_ text: String, to url: URL) throws -> URL {
        let data = Data(text.utf8)
        // 在写入协调之外比较：内容没变时其他监听者不用让出文件。
        if (try? Coordinated.read(url) { try Data(contentsOf: $0) }) == data { return url }
        try Coordinated.write(url) { url in
            let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
            try data.write(to: url, options: .atomic)
            // 原子写入会替换文件。尽量保留创建时间以免影响排序，恢复失败不影响已保存的内容。
            if let created {
                try? FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path)
            }
        }
        return url
    }
}
