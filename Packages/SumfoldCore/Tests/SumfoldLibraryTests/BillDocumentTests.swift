import Foundation
import SumfoldCore
import SumfoldLibrary
import Testing

@MainActor
struct BillDocumentTests {
    private let fileManager = FileManager.default

    @Test func opensTheTextAndEvaluatesIt() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("# 房租\r\n¥4800\n", to: url)
            let empty = root.appending(path: "Untitled.sumfold")
            try write("", to: empty)

            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            #expect(document.text == "# 房租\n¥4800\n")
            #expect(document.evaluation.total.fileTotal?.value == 4800)
            #expect(document.displayTitle == "房租")
            #expect(!document.hasUnsavedEdits)
            #expect(try await BillDocument.open(empty, precision: 2, rates: .builtIn).displayTitle == "Untitled")
        }
    }

    @Test func openingAFileThatCannotBeReadThrows() async throws {
        try await withTemporaryDirectory { root in
            let broken = root.appending(path: "Broken.sumfold")
            try Data([0x24, 0x31, 0xFF, 0xFE]).write(to: broken)

            await #expect(throws: (any Error).self) {
                try await BillDocument.open(broken, precision: 2, rates: .builtIn)
            }
            await #expect(throws: (any Error).self) {
                try await BillDocument.open(root.appending(path: "missing.sumfold"), precision: 2, rates: .builtIn)
            }
        }
    }

    @Test func precisionChangeReevaluates() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n10 / 3", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            document.precision = 4

            #expect(document.evaluation == Calculator.evaluate("a\n10 / 3", precision: 4, rates: .builtIn))
        }
    }

    @Test func saveWritesOnlyEdits() async throws {
        try await withTemporaryDirectory { root in
            // 首行与文件名一致，避免保存时改名。
            let url = root.appending(path: "a.sumfold")
            try write("a\n$1", to: url)
            let past = Date(timeIntervalSince1970: 1_000_000_000)
            try fileManager.setAttributes([.modificationDate: past], ofItemAtPath: url.path)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            try await document.save()
            #expect(try fileManager.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == past)

            document.edit("a\n$2") { _ in }
            #expect(document.hasUnsavedEdits)
            try await document.save()

            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n$2")
            #expect(!document.hasUnsavedEdits)
        }
    }

    @Test func editsAreSavedAfterAPause() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            document.edit("a\n2") { _ in }
            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n1")

            try await waitUntil { !document.hasUnsavedEdits }
            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n2")
        }
    }

    @Test func saveDoesNotRecreateAMissingFile() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            try fileManager.removeItem(at: url)

            document.edit("a\n2") { _ in }
            await #expect(throws: LibraryError.fileMissing) { try await document.save() }

            #expect(!fileManager.fileExists(atPath: url.path))
            #expect(document.text == "a\n2")
            #expect(document.hasUnsavedEdits)
        }
    }

    @Test func savingWithoutEditsIgnoresAMissingFile() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            try fileManager.removeItem(at: url)

            try await document.save()

            #expect(!fileManager.fileExists(atPath: url.path))
        }
    }

    /// 写盘停住时移走所在文件夹，旧路径写不进去，要改写新路径。
    @Test(.timeLimit(.minutes(1)))
    func aMoveDuringASaveWritesToTheNewPath() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "Old").appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            let gate = WriteGate(url: url)
            NSFileCoordinator.addFilePresenter(gate)
            defer { NSFileCoordinator.removeFilePresenter(gate) }

            document.edit("a\n2") { _ in }
            let saving = Task { try await document.save() }
            await gate.waitUntilBlocked()
            // 不经过协调，否则会排在被拦住的写入后面。
            try fileManager.moveItem(at: root.appending(path: "Old"), to: root.appending(path: "New"))
            let moved = root.appending(path: "New").appending(path: "a.sumfold")
            document.url = moved
            gate.release()
            try await saving.value

            #expect(try String(contentsOf: moved, encoding: .utf8) == "a\n2")
            #expect(!fileManager.fileExists(atPath: url.path))
            #expect(!document.hasUnsavedEdits)
        }
    }

    // MARK: 输入法组字期间

    @Test func outsideChangesAreLoadedAfterACancelledComposition() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            document.isComposing = true

            try write("a\n3", to: url)
            try await document.reloadFromDisk()
            #expect(document.text == "a\n1")
            #expect(document.reloadCount == 0)

            document.isComposing = false

            try await waitUntil { document.text == "a\n3" }
            #expect(document.reloadCount == 1)
            #expect(!document.hasUnsavedEdits)
        }
    }

    /// 换账单、退出和关窗都先保存，组字中的字母要一起写进文件。
    @Test func savingCommitsTheComposition() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            document.commitComposition = { [unowned document] in
                document.edit("a\n1 ni") { _ in }
                document.isComposing = false
            }

            try await document.save()
            #expect(document.text == "a\n1")

            document.isComposing = true
            try await document.save()

            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n1 ni")
            #expect(!document.hasUnsavedEdits)
        }
    }

    @Test func aCommittedCompositionWinsOverOutsideChanges() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            document.isComposing = true
            try write("a\n3", to: url)
            try await document.reloadFromDisk()

            document.edit("a\n2") { _ in }
            document.isComposing = false

            try await waitUntil { !document.hasUnsavedEdits }
            #expect(document.text == "a\n2")
            #expect(document.reloadCount == 0)
            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n2")
        }
    }

    @Test func saveThrowsWhenItCannotTellWhetherTheFileExists() async throws {
        try await withTemporaryDirectory { root in
            let folder = root.appending(path: "Locked")
            let url = folder.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            defer { try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

            document.edit("a\n2") { _ in }
            try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)

            await #expect(throws: (any Error).self) { try await document.save() }
            #expect(document.hasUnsavedEdits)
        }
    }

    /// 两种写法在 Swift 中相等，但 UTF-16 长度不同，会影响高亮位置。
    @Test func editKeepsTheEditorsUnicodeForm() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("# caf\u{E9}", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            document.edit("# cafe\u{301}") { _ in }

            #expect(document.text.utf16.count == 7)
            #expect(document.hasUnsavedEdits)
        }
    }

    @Test func reloadTakesOutsideChangesWhenThereAreNoEdits() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            try await document.reloadFromDisk()
            #expect(document.reloadCount == 0)

            try write("# a\n$5", to: url)
            try await document.reloadFromDisk()

            #expect(document.text == "# a\n$5")
            #expect(document.evaluation.total.fileTotal?.value == 5)
            #expect(document.reloadCount == 1)
            #expect(!document.hasUnsavedEdits)
        }
    }

    @Test func reloadKeepsTheEditorTextWhenBothChanged() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            document.edit("a\n2") { _ in }

            try write("a\n3", to: url)
            try await document.reloadFromDisk()

            #expect(document.text == "a\n2")
            #expect(document.reloadCount == 0)
            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n2")
        }
    }

    @Test func savesToTheURLItWasMovedTo() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            let folder = try Library.createFolder(in: root, base: "Trip")
            let moved = try Library.move(url, into: folder)

            document.url = moved
            document.edit("a\n2") { _ in }
            try await document.save()

            #expect(try String(contentsOf: moved, encoding: .utf8) == "a\n2")
            #expect(!fileManager.fileExists(atPath: url.path))
        }
    }

    // MARK: 文件名跟着首行标题走

    @Test func saveRenamesTheFileAfterTheTitleAndReportsIt() async throws {
        try await withTemporaryDirectory { root in
            let url = try Library.createBill(in: root, base: "Untitled")
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            var renames: [[String]] = []
            document.onRename = { renames.append([$0.lastPathComponent, $1.lastPathComponent]) }

            document.edit("# 房租\n¥4800") { _ in }
            try await document.save()

            let renamed = root.appending(path: "房租.sumfold")
            #expect(document.url == renamed)
            #expect(renames == [["Untitled.sumfold", "房租.sumfold"]])
            #expect(try String(contentsOf: renamed, encoding: .utf8) == "# 房租\n¥4800")
            #expect(!fileManager.fileExists(atPath: url.path))

            document.edit("\n¥4800") { _ in }
            try await document.save()

            #expect(document.url == renamed)
            #expect(renames.count == 1)
        }
    }

    @Test func autosaveAlsoRenames() async throws {
        try await withTemporaryDirectory { root in
            let url = try Library.createBill(in: root, base: "Untitled")
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            document.edit("水电\n¥236") { _ in }

            let renamed = root.appending(path: "水电.sumfold")
            try await waitUntil { document.url == renamed }
            #expect(try fileManager.contentsOfDirectory(atPath: root.path) == ["水电.sumfold"])
        }
    }

    /// 导出面板打开期间，自动保存可能触发改名。
    @Test func theURLBeforeARenameResolvesToTheCurrentOne() async throws {
        try await withTemporaryDirectory { root in
            let old = root.appending(path: "Library").appending(path: "年度.sumfold")
            try write("年度\n¥1", to: old)
            let document = try await BillDocument.open(old, precision: 2, rates: .builtIn)
            let other = root.appending(path: "Library").appending(path: "other.sumfold")
            #expect(document.currentURL(of: old) == old)
            #expect(document.currentURL(of: other) == nil)

            document.edit("年度汇总\n¥1") { _ in }
            try await document.save()

            let renamed = root.appending(path: "Library").appending(path: "年度汇总.sumfold")
            #expect(document.currentURL(of: old) == renamed)
            let destination = root.appending(path: "out")
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: false)
            let exported = try Library.export(
                try #require(document.currentURL(of: old)), to: destination,
                libraryRoot: root.appending(path: "Library"))
            #expect(exported.lastPathComponent == "年度汇总.sumfold")
            #expect(try String(contentsOf: exported, encoding: .utf8) == "年度汇总\n¥1")

            try write("年度\n¥2", to: old)
            #expect(document.currentURL(of: old) == nil)
        }
    }

    @Test func openingOrReloadingDoesNotRename() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "old name.sumfold")
            try write("房租\n¥1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)

            try await document.save()
            try write("水电\n¥2", to: url)
            try await document.reloadFromDisk()

            #expect(document.url == url)
            #expect(try fileManager.contentsOfDirectory(atPath: root.path) == ["old name.sumfold"])
        }
    }

    // MARK: 写盘期间

    @Test(.timeLimit(.minutes(1)))
    func editsDuringASaveAreSavedNext() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            let gate = WriteGate(url: url)
            NSFileCoordinator.addFilePresenter(gate)
            defer { NSFileCoordinator.removeFilePresenter(gate) }

            document.edit("a\n2") { _ in }
            let saving = Task { try await document.save() }
            await gate.waitUntilBlocked()
            document.edit("a\n3") { _ in }
            gate.release()
            try await saving.value

            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n2")
            #expect(document.text == "a\n3")
            #expect(document.hasUnsavedEdits)

            try await document.save()
            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n3")
            #expect(!document.hasUnsavedEdits)
        }
    }

    /// 第一次保存卡在写盘时又保存一次，磁盘最终是最新内容。
    @Test(.timeLimit(.minutes(1)))
    func aSecondSaveWaitsForTheFirst() async throws {
        try await withTemporaryDirectory { root in
            let url = root.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            let gate = WriteGate(url: url)
            NSFileCoordinator.addFilePresenter(gate)
            defer { NSFileCoordinator.removeFilePresenter(gate) }

            document.edit("a\n2") { _ in }
            let first = Task { try await document.save() }
            await gate.waitUntilBlocked()
            document.edit("a\n3") { _ in }
            let second = Task { try await document.save() }
            try await Task.sleep(for: .milliseconds(300))
            gate.release()
            try await first.value
            try await second.value

            #expect(try String(contentsOf: url, encoding: .utf8) == "a\n3")
            #expect(!document.hasUnsavedEdits)
        }
    }

    // MARK: 保存失败

    @Test func repeatedAutosaveFailuresAreReportedOnce() async throws {
        try await withTemporaryDirectory { root in
            let folder = root.appending(path: "Locked")
            let url = folder.appending(path: "a.sumfold")
            try write("a\n1", to: url)
            let document = try await BillDocument.open(url, precision: 2, rates: .builtIn)
            var errors = 0
            func lock(_ locked: Bool) throws {
                try FileManager.default.setAttributes(
                    [.posixPermissions: locked ? 0o555 : 0o755], ofItemAtPath: folder.path)
            }
            defer { try? lock(false) }

            try lock(true)
            document.edit("a\n2") { _ in errors += 1 }
            try await Task.sleep(for: .seconds(1))
            document.edit("a\n3") { _ in errors += 1 }
            try await Task.sleep(for: .seconds(1))
            #expect(errors == 1)
            #expect(document.hasUnsavedEdits)

            try lock(false)
            document.edit("a\n4") { _ in errors += 1 }
            try await waitUntil { try String(contentsOf: url, encoding: .utf8) == "a\n4" }

            try lock(true)
            document.edit("a\n5") { _ in errors += 1 }
            try await Task.sleep(for: .seconds(1))
            #expect(errors == 2)
        }
    }

    private func waitUntil(_ condition: () throws -> Bool) async throws {
        for _ in 0..<60 {
            if try condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("condition still false after 3 seconds")
    }
}
