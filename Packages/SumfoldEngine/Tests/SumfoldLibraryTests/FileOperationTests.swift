import Foundation
import SumfoldLibrary
import Testing

struct FileOperationTests {
    private let fileManager = FileManager.default

    @Test func createsUniquelyNamedEmptyBillsAndFoldersFromTheGivenBase() async throws {
        try await withTemporaryDirectory { root in
            let first = try Library.createBill(in: root, base: "未命名")
            let second = try Library.createBill(in: root, base: "未命名")
            let folder = try Library.createFolder(in: root, base: "未命名文件夹")
            let secondFolder = try Library.createFolder(in: root, base: "未命名文件夹")

            #expect(first.lastPathComponent == "未命名.sumfold")
            #expect(second.lastPathComponent == "未命名 2.sumfold")
            #expect(try Data(contentsOf: first).isEmpty)
            #expect(folder.lastPathComponent == "未命名文件夹")
            #expect(secondFolder.lastPathComponent == "未命名文件夹 2")
            #expect(try Library.scan(root, precision: 2, rates: .builtIn).folders.count == 2)
        }
    }

    @Test func renamesAFolderInPlace() async throws {
        try await withTemporaryDirectory { root in
            let folder = try newFolder(in: root)

            let renamed = try Library.rename(folder, to: "旅行.2026")

            #expect(renamed.lastPathComponent == "旅行.2026")
            #expect(fileManager.fileExists(atPath: renamed.path))
            #expect(!fileManager.fileExists(atPath: folder.path))
            #expect(try Library.rename(renamed, to: "旅行.2026") == renamed)
        }
    }

    @Test func renameChangingOnlyCaseWorks() async throws {
        try await withTemporaryDirectory { root in
            let rent = try Library.rename(try newFolder(in: root), to: "rent")

            let renamed = try Library.rename(rent, to: "Rent")

            #expect(try fileManager.contentsOfDirectory(atPath: root.path) == ["Rent"])
            #expect(renamed.lastPathComponent == "Rent")
        }
    }

    @Test(arguments: ["", "a/b", "a:b", ".hidden"])
    func renameRefusesInvalidNames(name: String) async throws {
        try await withTemporaryDirectory { root in
            let folder = try newFolder(in: root)

            #expect(throws: LibraryError.invalidName(name)) { try Library.rename(folder, to: name) }
            #expect(fileManager.fileExists(atPath: folder.path))
        }
    }

    @Test func renameFailsWhenTheNameIsTaken() async throws {
        try await withTemporaryDirectory { root in
            let first = try newFolder(in: root)
            let second = try newFolder(in: root)
            try Library.save("keep me", to: second.appending(path: "a.sumfold"))

            #expect(throws: (any Error).self) { try Library.rename(first, to: "Untitled Folder 2") }
            #expect(try String(contentsOf: second.appending(path: "a.sumfold"), encoding: .utf8) == "keep me")
            #expect(fileManager.fileExists(atPath: first.path))
        }
    }

    // MARK: 文件名跟着首行标题走

    // URL 里有特殊含义的字符也要原样进文件名，否则文档会指到错的路径。
    @Test(arguments: ["房租 12 月", "#房租", "## x", "a?b", "100%", "a%20b"])
    func renameToTitleUsesTheTitleAsTheFileName(title: String) async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)

            let renamed = try Library.renameToTitle(bill, title: title)

            #expect(renamed.lastPathComponent == "\(title).sumfold")
            #expect(try fileManager.contentsOfDirectory(atPath: root.path) == ["\(title).sumfold"])
            #expect(fileManager.fileExists(atPath: renamed.path))
        }
    }

    @Test func renameToTitleNumbersAClashLikeUntitled() async throws {
        try await withTemporaryDirectory { root in
            try Library.save("keep me", to: root.appending(path: "房租.sumfold"))
            try fileManager.createDirectory(
                at: root.appending(path: "房租 2.sumfold"), withIntermediateDirectories: false)
            let bill = try newBill(in: root)

            let renamed = try Library.renameToTitle(bill, title: "房租")

            #expect(renamed.lastPathComponent == "房租 3.sumfold")
            #expect(try String(contentsOf: root.appending(path: "房租.sumfold"), encoding: .utf8) == "keep me")
            #expect(!fileManager.fileExists(atPath: bill.path))
        }
    }

    @Test(arguments: ["", "   ", "...", " . "])
    func renameToTitleLeavesTheNameWhenTheTitleCleansToNothing(title: String) async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)

            #expect(try Library.renameToTitle(bill, title: title) == bill)
            #expect(fileManager.fileExists(atPath: bill.path))
        }
    }

    @Test(arguments: [
        ("a/b:c", "a-b-c"),
        ("  房租  ", "房租"),
        (".hidden", "hidden"),
        (".. . x ", "x"),
        ("x.y", "x.y"),
        (String(repeating: "长", count: 100), String(repeating: "长", count: 80)),
        (String(repeating: "a", count: 79) + " b", String(repeating: "a", count: 79)),
    ])
    func fileNameFromTitle(title: String, expected: String) {
        #expect(Library.fileName(fromTitle: title) == expected)
    }

    @Test func renameToTitleKeepsTheCurrentNameWhenItIsTheResult() async throws {
        try await withTemporaryDirectory { root in
            try Library.save("other", to: root.appending(path: "房租.sumfold"))
            let numbered = root.appending(path: "房租 2.sumfold")
            try Library.save("mine", to: numbered)
            let exact = root.appending(path: "水电.sumfold")
            try Library.save("exact", to: exact)

            // 「房租」被别人占着，算出的「房租 2」正是自己。
            #expect(try Library.renameToTitle(numbered, title: "房租") == numbered)
            #expect(try Library.renameToTitle(exact, title: "水电") == exact)
            #expect(
                try fileManager.contentsOfDirectory(atPath: root.path).sorted()
                    == ["房租 2.sumfold", "房租.sumfold", "水电.sumfold"].sorted())
        }
    }

    @Test func renameToTitleChangingOnlyCaseWorks() async throws {
        try await withTemporaryDirectory { root in
            let rent = root.appending(path: "rent.sumfold")
            try Library.save("Rent\n$1", to: rent)

            let renamed = try Library.renameToTitle(rent, title: "Rent")

            #expect(renamed.lastPathComponent == "Rent.sumfold")
            #expect(try fileManager.contentsOfDirectory(atPath: root.path) == ["Rent.sumfold"])
        }
    }

    @Test func renameToTitleUpdatesTheManualOrder() async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)
            try Library.save("", to: root.appending(path: "b.sumfold"))
            try Library.saveManualOrder(["b.sumfold", "Untitled.sumfold"], in: root)

            let renamed = try Library.renameToTitle(bill, title: "房租")

            #expect(Library.manualOrder(in: root) == ["b.sumfold", renamed.lastPathComponent])
        }
    }

    // MARK: 路径重映射和移动

    @Test func relocatedPathFollowsAMovedItemAndItsDescendants() {
        #expect(Library.relocatedPath("/r/a", from: "/r/a", to: "/r/b/a") == "/r/b/a")
        #expect(Library.relocatedPath("/r/a/x/y.sumfold", from: "/r/a", to: "/r/c") == "/r/c/x/y.sumfold")
        #expect(Library.relocatedPath("/r/ab", from: "/r/a", to: "/r/c") == nil)
        #expect(Library.relocatedPath("/r", from: "/r/a", to: "/r/c") == nil)
        #expect(Library.relocatedPath("记账/2026", from: "记账", to: "账本") == "账本/2026")
    }

    @Test func moveDestinationsExcludeTheItemAndItsDescendants() async throws {
        try await withTemporaryDirectory { root in
            for path in ["a/b/c", "ab", "d"] {
                try fileManager.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
            }
            let tree = try Library.scan(root, precision: 2, rates: .builtIn)

            let forA = Library.moveDestinations(for: root.appending(path: "a"), in: tree)
            let forBill = Library.moveDestinations(for: root.appending(path: "a/b/x.sumfold"), in: tree)

            #expect(forA.map(\.name) == [root.lastPathComponent, "ab", "d"])
            #expect(forBill.map(\.name) == [root.lastPathComponent, "a", "b", "c", "ab", "d"])
        }
    }

    @Test func theListShowsBillsOfTheSelectedFolderAndItsDescendants() {
        let selected = URL(filePath: "/r/a", directoryHint: .isDirectory)

        #expect(Library.listShowsBills(in: URL(filePath: "/r/x"), whenSelected: nil))
        #expect(Library.listShowsBills(in: URL(filePath: "/r/a"), whenSelected: selected))
        #expect(Library.listShowsBills(in: URL(filePath: "/r/a/b/c"), whenSelected: selected))
        #expect(!Library.listShowsBills(in: URL(filePath: "/r/ab"), whenSelected: selected))
        #expect(!Library.listShowsBills(in: URL(filePath: "/r"), whenSelected: selected))
    }

    @Test func theCurrentFolderOfAnItemIsItsParentOnly() {
        let root = URL(filePath: "/r", directoryHint: .isDirectory)
        let bill = root.appending(path: "a/x.sumfold")
        let folder = root.appending(path: "a/b", directoryHint: .isDirectory)

        #expect(Library.isCurrentFolder(root.appending(path: "a", directoryHint: .isDirectory), of: bill))
        #expect(Library.isCurrentFolder(root.appending(path: "a"), of: folder))
        #expect(!Library.isCurrentFolder(root, of: bill))
        #expect(!Library.isCurrentFolder(folder, of: bill))
        #expect(!Library.isCurrentFolder(root.appending(path: "ab"), of: root.appending(path: "a/x.sumfold")))
    }

    @Test func movingOrRenamingAFolderKeepsItsManualOrder() async throws {
        try await withTemporaryDirectory { root in
            let folder = root.appending(path: "x")
            try write("", to: folder.appending(path: "a.sumfold"))
            try write("", to: folder.appending(path: "b.sumfold"))
            try Library.saveManualOrder(["b.sumfold", "a.sumfold"], in: folder)
            let target = try newFolder(in: root)

            let moved = try Library.move(folder, into: target)
            let renamed = try Library.rename(moved, to: "y")

            #expect(Library.manualOrder(in: renamed) == ["b.sumfold", "a.sumfold"])
        }
    }

    // MARK: 读取

    @Test func readNormalizesLineBreaksAndRefusesTextThatIsNotUTF8() async throws {
        try await withTemporaryDirectory { root in
            let good = root.appending(path: "a.sumfold")
            try Data("# 房租\r\n¥4800".utf8).write(to: good)
            let broken = root.appending(path: "b.sumfold")
            try Data([0x24, 0x31, 0xFF, 0xFE]).write(to: broken)

            #expect(try Library.read(good) == "# 房租\n¥4800")
            let error = #expect(throws: CocoaError.self) { try Library.read(broken) }
            #expect(error?.code == .fileReadInapplicableStringEncoding)
            #expect(throws: (any Error).self) { try Library.read(root.appending(path: "missing.sumfold")) }
        }
    }

    @Test func movesIntoAnotherFolder() async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)
            let folder = try newFolder(in: root)

            let moved = try Library.move(bill, into: folder)

            #expect(moved == folder.appending(path: "Untitled.sumfold"))
            #expect(fileManager.fileExists(atPath: moved.path))
            #expect(!fileManager.fileExists(atPath: bill.path))
            #expect(try Library.move(moved, into: folder) == moved)
        }
    }

    @Test func moveFailsOnNameClash() async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)
            let folder = try newFolder(in: root)
            try Library.save("keep me", to: try newBill(in: folder))

            #expect(throws: (any Error).self) { try Library.move(bill, into: folder) }
            #expect(try String(contentsOf: folder.appending(path: "Untitled.sumfold"), encoding: .utf8) == "keep me")
            #expect(fileManager.fileExists(atPath: bill.path))
        }
    }

    @Test func refusesMovingAFolderIntoItselfOrADescendant() async throws {
        try await withTemporaryDirectory { root in
            let a = root.appending(path: "a")
            let child = a.appending(path: "b")
            try fileManager.createDirectory(at: child, withIntermediateDirectories: true)
            let sibling = root.appending(path: "ab")
            try fileManager.createDirectory(at: sibling, withIntermediateDirectories: false)

            #expect(throws: LibraryError.moveIntoItself) { try Library.move(a, into: a) }
            #expect(throws: LibraryError.moveIntoItself) { try Library.move(a, into: child) }
            #expect(fileManager.fileExists(atPath: child.path))

            #expect(try Library.move(a, into: sibling) == sibling.appending(path: "a"))
            #expect(fileManager.fileExists(atPath: sibling.appending(path: "a/b").path))
        }
    }

    @Test func trashMovesTheItemToTheTrash() async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)

            let trashed = try Library.trash(bill)
            defer { try? fileManager.removeItem(at: trashed) }

            #expect(!fileManager.fileExists(atPath: bill.path))
            #expect(fileManager.fileExists(atPath: trashed.path))
            #expect(trashed.pathComponents.contains(".Trash"))
        }
    }

    @Test func saveWritesUTF8AndSkipsUnchangedText() async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)
            try Library.save("# 房租\n¥4800\n", to: bill)
            #expect(try Data(contentsOf: bill) == Data("# 房租\n¥4800\n".utf8))
            let past = Date(timeIntervalSince1970: 1_000_000_000)
            try fileManager.setAttributes([.modificationDate: past], ofItemAtPath: bill.path)

            try Library.save("# 房租\n¥4800\n", to: bill)
            #expect(try modificationDate(bill) == past)

            try Library.save("# 房租\n¥5000\n", to: bill)
            #expect(try modificationDate(bill) != past)
            #expect(try String(contentsOf: bill, encoding: .utf8) == "# 房租\n¥5000\n")
        }
    }

    @Test func saveKeepsTheCreationDate() async throws {
        try await withTemporaryDirectory { root in
            let bill = try newBill(in: root)
            let past = Date(timeIntervalSince1970: 1_000_000_000)
            try fileManager.setAttributes([.creationDate: past], ofItemAtPath: bill.path)

            try Library.save("¥1", to: bill)

            #expect(try fileManager.attributesOfItem(atPath: bill.path)[.creationDate] as? Date == past)
        }
    }

    @Test func saveCreatesAMissingFile() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "New.sumfold")

            try Library.save("1", to: url)

            #expect(try String(contentsOf: url, encoding: .utf8) == "1")
        }
    }

    private func newBill(in folder: URL) throws -> URL {
        try Library.createBill(in: folder, base: "Untitled")
    }

    private func newFolder(in folder: URL) throws -> URL {
        try Library.createFolder(in: folder, base: "Untitled Folder")
    }

    private func modificationDate(_ url: URL) throws -> Date? {
        try fileManager.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }
}
