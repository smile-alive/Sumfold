import Foundation
import SumfoldLibrary
import Testing

struct TransferTests {
    private let fileManager = FileManager.default

    private func layout(in directory: URL) throws -> (library: URL, outside: URL) {
        let library = directory.appending(path: "library", directoryHint: .isDirectory)
        let outside = directory.appending(path: "outside", directoryHint: .isDirectory)
        for url in [library, outside] {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
        }
        return (library, outside)
    }

    private func names(in folder: URL) throws -> [String] {
        try fileManager.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func text(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: 导入

    @Test func importsASingleBillAndLeavesTheSourceInPlace() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let source = outside.appending(path: "房租.sumfold")
            try write("房租\n$1,200", to: source)

            let result = Library.importItems([source], into: library, libraryRoot: library)

            #expect(result.imported == [library.appending(path: "房租.sumfold")])
            #expect(result.failures.isEmpty)
            #expect(try text(library.appending(path: "房租.sumfold")) == "房租\n$1,200")
            #expect(fileManager.fileExists(atPath: source.path))
        }
    }

    @Test func importsSeveralBillsInOrder() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let sources = ["b", "a", "c"].map { outside.appending(path: "\($0).sumfold") }
            for source in sources { try write(source.lastPathComponent, to: source) }

            let result = Library.importItems(sources, into: library, libraryRoot: library)

            #expect(result.imported.map(\.lastPathComponent) == ["b.sumfold", "a.sumfold", "c.sumfold"])
            #expect(try names(in: library) == ["a.sumfold", "b.sumfold", "c.sumfold"])
        }
    }

    @Test func importsAFolderRecursivelyAsIs() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let folder = outside.appending(path: "旅行.2026", directoryHint: .isDirectory)
            try write("a", to: folder.appending(path: "a.sumfold"))
            try write("b", to: folder.appending(path: "深层/b.sumfold"))
            try write("keep", to: folder.appending(path: "notes.txt"))
            let target = library.appending(path: "家", directoryHint: .isDirectory)
            try fileManager.createDirectory(at: target, withIntermediateDirectories: false)

            let result = Library.importItems([folder], into: target, libraryRoot: library)

            let copy = target.appending(path: "旅行.2026")
            #expect(result.imported == [copy])
            #expect(try text(copy.appending(path: "a.sumfold")) == "a")
            #expect(try text(copy.appending(path: "深层/b.sumfold")) == "b")
            #expect(try text(copy.appending(path: "notes.txt")) == "keep")
        }
    }

    @Test func numbersNameClashesForBillsAndFolders() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let bill = outside.appending(path: "a.sumfold")
            try write("new", to: bill)
            try write("old", to: library.appending(path: "a.sumfold"))
            let folder = outside.appending(path: "旅行.2026", directoryHint: .isDirectory)
            try write("x", to: folder.appending(path: "x.sumfold"))
            try fileManager.createDirectory(
                at: library.appending(path: "旅行.2026"), withIntermediateDirectories: false)

            let first = Library.importItems([bill, folder], into: library, libraryRoot: library)
            let second = Library.importItems([bill], into: library, libraryRoot: library)

            #expect(first.imported.map(\.lastPathComponent) == ["a 2.sumfold", "旅行.2026 2"])
            #expect(second.imported.map(\.lastPathComponent) == ["a 3.sumfold"])
            #expect(try text(library.appending(path: "a.sumfold")) == "old")
            #expect(try text(library.appending(path: "a 2.sumfold")) == "new")
            #expect(try text(library.appending(path: "旅行.2026 2/x.sumfold")) == "x")
        }
    }

    @Test func refusesFilesThatAreNotBillsAndStillImportsTheRest() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let note = outside.appending(path: "note.txt")
            let bill = outside.appending(path: "a.sumfold")
            try write("n", to: note)
            try write("a", to: bill)

            let result = Library.importItems([note, bill], into: library, libraryRoot: library)

            #expect(result.imported == [library.appending(path: "a.sumfold")])
            #expect(result.failures.map(\.source) == [note])
            #expect(result.failures.first?.error as? LibraryError == .notABill("note.txt"))
            #expect(try names(in: library) == ["a.sumfold"])
        }
    }

    @Test func refusesPackagesBecauseTheLibrarySkipsThem() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let package = outside.appending(path: "Expenses.app", directoryHint: .isDirectory)
            try write("a", to: package.appending(path: "a.sumfold"))

            let result = Library.importItems([package], into: library, libraryRoot: library)

            #expect(result.imported.isEmpty)
            #expect(result.failures.first?.error as? LibraryError == .notABill("Expenses.app"))
            #expect(try names(in: library).isEmpty)
        }
    }

    @Test func refusesHiddenSourcesAndStillImportsTheRest() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let hiddenBill = outside.appending(path: ".foo.sumfold")
            let hiddenFolder = outside.appending(path: ".secret", directoryHint: .isDirectory)
            let bill = outside.appending(path: "a.sumfold")
            try write("h", to: hiddenBill)
            try write("s", to: hiddenFolder.appending(path: "s.sumfold"))
            try write("a", to: bill)

            let result = Library.importItems([hiddenBill, hiddenFolder, bill], into: library, libraryRoot: library)

            #expect(result.imported == [library.appending(path: "a.sumfold")])
            #expect(result.failures.map(\.source) == [hiddenBill, hiddenFolder])
            #expect(
                result.failures.compactMap { $0.error as? LibraryError } == [
                    .invalidName(".foo.sumfold"), .invalidName(".secret"),
                ])
            #expect(try names(in: library) == ["a.sumfold"])
        }
    }

    @Test func reportsASourceThatDoesNotExist() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let missing = outside.appending(path: "gone.sumfold")

            let result = Library.importItems([missing], into: library, libraryRoot: library)

            #expect(result.imported.isEmpty)
            #expect(result.failures.map(\.source) == [missing])
        }
    }

    @Test func aFolderThatFailsHalfwayLeavesNothingBehind() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let folder = outside.appending(path: "旅行", directoryHint: .isDirectory)
            try write("a", to: folder.appending(path: "a.sumfold"))
            let locked = folder.appending(path: "b.sumfold")
            try write("b", to: locked)
            try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            defer { try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }

            let result = Library.importItems([folder], into: library, libraryRoot: library)

            #expect(result.imported.isEmpty)
            #expect(result.failures.map(\.source) == [folder])
            // 也检查隐藏的临时副本。
            #expect(try names(in: library).isEmpty)
        }
    }

    @Test func refusesSourcesThatAreAlreadyInTheLibrary() async throws {
        try await withTemporaryDirectory { directory in
            let (library, _) = try layout(in: directory)
            let bill = library.appending(path: "a.sumfold")
            let folder = library.appending(path: "家", directoryHint: .isDirectory)
            try write("a", to: bill)
            try write("b", to: folder.appending(path: "b.sumfold"))
            let other = library.appending(path: "其他", directoryHint: .isDirectory)
            try fileManager.createDirectory(at: other, withIntermediateDirectories: false)

            let result = Library.importItems([bill, folder, library], into: other, libraryRoot: library)

            #expect(result.imported.isEmpty)
            #expect(
                result.failures.compactMap { $0.error as? LibraryError } == [
                    .alreadyInLibrary("a.sumfold"), .alreadyInLibrary("家"),
                    .alreadyInLibrary("library"),
                ])
            #expect(try names(in: other).isEmpty)
        }
    }

    @Test func refusesAFolderThatContainsTheTargetFolder() async throws {
        try await withTemporaryDirectory { directory in
            let (library, _) = try layout(in: directory)

            let result = Library.importItems([directory], into: library, libraryRoot: library)

            #expect(result.imported.isEmpty)
            #expect(
                result.failures.first?.error as? LibraryError == .copyIntoItself(directory.lastPathComponent))
            #expect(try names(in: library).isEmpty)
        }
    }

    // MARK: 导出

    @Test func exportsABillAsIsAndKeepsTheOriginal() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let bill = library.appending(path: "房租.sumfold")
            try write("房租\n$1,200", to: bill)

            let copy = try Library.export(bill, to: outside, libraryRoot: library)

            #expect(copy == outside.appending(path: "房租.sumfold"))
            #expect(try text(copy) == "房租\n$1,200")
            #expect(fileManager.fileExists(atPath: bill.path))
        }
    }

    @Test func exportsAFolderRecursively() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let folder = library.appending(path: "旅行", directoryHint: .isDirectory)
            try write("a", to: folder.appending(path: "a.sumfold"))
            try write("b", to: folder.appending(path: "深层/b.sumfold"))

            let copy = try Library.export(folder, to: outside, libraryRoot: library)

            #expect(copy == outside.appending(path: "旅行"))
            #expect(try text(copy.appending(path: "a.sumfold")) == "a")
            #expect(try text(copy.appending(path: "深层/b.sumfold")) == "b")
            #expect(fileManager.fileExists(atPath: folder.path))
        }
    }

    @Test func exportNumbersNameClashes() async throws {
        try await withTemporaryDirectory { directory in
            let (library, outside) = try layout(in: directory)
            let bill = library.appending(path: "a.sumfold")
            let folder = library.appending(path: "旅行.2026", directoryHint: .isDirectory)
            try write("new", to: bill)
            try write("x", to: folder.appending(path: "x.sumfold"))
            try write("old", to: outside.appending(path: "a.sumfold"))
            try fileManager.createDirectory(
                at: outside.appending(path: "旅行.2026"), withIntermediateDirectories: false)

            let billCopy = try Library.export(bill, to: outside, libraryRoot: library)
            let folderCopy = try Library.export(folder, to: outside, libraryRoot: library)
            let billCopyAgain = try Library.export(bill, to: outside, libraryRoot: library)

            #expect(billCopy.lastPathComponent == "a 2.sumfold")
            #expect(folderCopy.lastPathComponent == "旅行.2026 2")
            #expect(billCopyAgain.lastPathComponent == "a 3.sumfold")
            #expect(try text(outside.appending(path: "a.sumfold")) == "old")
            #expect(try text(billCopy) == "new")
        }
    }

    @Test func refusesToExportIntoTheLibrary() async throws {
        try await withTemporaryDirectory { directory in
            let (library, _) = try layout(in: directory)
            let folder = library.appending(path: "家", directoryHint: .isDirectory)
            let bill = folder.appending(path: "a.sumfold")
            try write("a", to: bill)

            #expect(throws: LibraryError.exportIntoLibrary) {
                try Library.export(bill, to: library, libraryRoot: library)
            }
            #expect(throws: LibraryError.exportIntoLibrary) {
                try Library.export(folder, to: folder, libraryRoot: library)
            }
            #expect(try names(in: folder) == ["a.sumfold"])
        }
    }
}
