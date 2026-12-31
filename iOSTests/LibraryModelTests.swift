import Foundation
import SumfoldLibrary
import Testing

@testable import Sumfold

/// 每个测试用独立的账单库和偏好，不碰宿主 app 的数据。
struct LibraryModelTests {
    @Test func renamingTheFolderDuringUndoStillDeletesTheBill() async throws {
        try await withModel(bills: ["Travel/Paris", "Travel/Rome"]) { model, root in
            let travel = root.appending(path: "Travel")
            model.sidebarSelection = .folder(try #require(model.folder(at: travel)).url)
            await model.trashBill(travel.appending(path: "Paris.sumfold"), title: "Paris").value
            #expect(model.allBills.map(\.title) == ["Rome"])

            await model.commitFolderName("Trips", for: .rename(travel)).value

            let trips = root.appending(path: "Trips")
            #expect(model.selectedFolder?.path == trips.path)
            #expect(model.allBills.map(\.title) == ["Rome"])
            #expect(model.pendingTrash?.url.path == trips.appending(path: "Paris.sumfold").path)

            await model.commitPendingTrash()?.value

            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
            #expect(!FileManager.default.fileExists(atPath: trips.appending(path: "Paris.sumfold").path))
            #expect(model.allBills.map(\.title) == ["Rome"])
        }
    }

    /// 删除排在改名后面执行时，也要用改名后的路径，而且被删的账单中途不能重新出现在列表里。
    @Test func deletionQueuedBehindARenameUsesTheNewPath() async throws {
        try await withModel(bills: ["Travel/Paris"]) { model, root in
            let travel = root.appending(path: "Travel")
            await model.trashBill(travel.appending(path: "Paris.sumfold"), title: "Paris").value

            let rename = model.commitFolderName("Trips", for: .rename(travel))
            let deletion = model.commitPendingTrash()
            #expect(model.pendingTrash == nil)
            #expect(model.allBills.isEmpty)
            await rename.value
            await deletion?.value

            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Trips/Paris.sumfold").path))
            #expect(model.allBills.isEmpty)
        }
    }

    @Test func undoRestoresTheBill() async throws {
        try await withModel(bills: ["Notes"]) { model, root in
            await model.trashBill(root.appending(path: "Notes.sumfold"), title: "Notes").value
            #expect(model.allBills.isEmpty)

            model.undoTrash()

            #expect(model.allBills.map(\.title) == ["Notes"])
            #expect(model.pendingTrash == nil)
        }
    }

    /// 文件夹被外部删掉后，位置回到全部账单，iOS 的文件夹页据此关闭。
    @Test func removedFolderFallsBackToAllBills() async throws {
        try await withModel(bills: ["Travel/Paris", "Notes"]) { model, root in
            let travel = root.appending(path: "Travel")
            model.sidebarSelection = .folder(try #require(model.folder(at: travel)).url)
            try FileManager.default.removeItem(at: travel)

            await rescan(model) { model.folder(at: travel) == nil }

            #expect(model.sidebarSelection == .allBills)
        }
    }

    @Test func aFailedSaveKeepsTheBillUntilItsChangesAreDiscarded() async throws {
        try await withModel(bills: ["Notes", "Paris"]) { model, root in
            let notes = try await openBill("Notes", in: model)
            let paris = try #require(model.allBills.first { $0.title == "Paris" }).url
            notes.edit("# Notes\n2") { _ in }
            try FileManager.default.removeItem(at: notes.url)

            model.selectedBill = paris
            await model.documentSwitchSettled()

            #expect(model.selectedBill?.path == notes.url.path)
            #expect(model.document === notes)
            #expect(notes.text == "# Notes\n2")
            #expect(model.unsavedSwitch?.message == LibraryModel.message(for: LibraryError.fileMissing))

            model.discardUnsavedChanges(andOpen: model.unsavedSwitch?.target)
            await model.documentSwitchSettled()

            #expect(model.document?.url.path == paris.path)
        }
    }

    @Test func aDeletedFileKeepsTheOpenBillWithUnsavedEdits() async throws {
        try await withModel(bills: ["Notes"]) { model, root in
            let notes = try await openBill("Notes", in: model)
            notes.edit("# Notes\n2") { _ in }
            try FileManager.default.removeItem(at: notes.url)

            await rescan(model) { model.allBills.isEmpty }
            await model.documentSwitchSettled()

            #expect(model.selectedBill?.path == notes.url.path)
            #expect(model.document === notes)
            #expect(notes.text == "# Notes\n2")
            #expect(model.unsavedSwitch == nil)
        }
    }

    @Test func deletingTheFolderDuringUndoDeletesTheBillFirst() async throws {
        try await withModel(bills: ["Travel/Paris", "Notes"]) { model, root in
            let travel = root.appending(path: "Travel")
            await model.trashBill(travel.appending(path: "Paris.sumfold"), title: "Paris").value

            let folder = try #require(model.folder(at: travel)).url
            await model.trash(folder).value

            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
            #expect(model.pendingTrash == nil)
            #expect(!FileManager.default.fileExists(atPath: travel.path))
            #expect(model.allBills.map(\.title) == ["Notes"])
        }
    }

    /// 撤销掉的账单过了自己的时限仍在。另一份账单到时真正删除，顺带等过了前一份的时限。
    @Test func deletionHappensAfterTheUndoPeriodUnlessUndone() async throws {
        try await withModel(bills: ["Gone", "Kept"]) { model, root in
            let gone = root.appending(path: "Gone.sumfold")
            let kept = root.appending(path: "Kept.sumfold")
            await model.trashBill(kept, title: "Kept").value
            model.trashUndoManager.undo()
            #expect(model.allBills.map(\.title) == ["Gone", "Kept"])

            await model.trashBill(gone, title: "Gone").value
            for _ in 0..<100 where FileManager.default.fileExists(atPath: gone.path) {
                try await Task.sleep(for: .milliseconds(100))
            }

            #expect(!FileManager.default.fileExists(atPath: gone.path))
            #expect(FileManager.default.fileExists(atPath: kept.path))
            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
        }
    }

    /// 系统的撤销提醒挂过时限或切到后台都不删，点「撤销」仍能恢复；取消后照常删除。
    @Test func deletionWaitsForTheUndoPrompt() async throws {
        try await withModel(bills: ["Gone", "Kept"]) { model, root in
            let gone = root.appending(path: "Gone.sumfold")
            await model.trashBill(root.appending(path: "Kept.sumfold"), title: "Kept").value
            model.waitForUndoPrompt { true }
            try await Task.sleep(for: .seconds(6))
            model.finishBeforeSuspending()
            #expect(model.pendingTrash != nil)
            model.trashUndoManager.undo()
            #expect(model.allBills.map(\.title) == ["Gone", "Kept"])

            await model.trashBill(gone, title: "Gone").value
            var isShown = true
            model.waitForUndoPrompt { isShown }
            isShown = false
            for _ in 0..<100 where FileManager.default.fileExists(atPath: gone.path) {
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(!FileManager.default.fileExists(atPath: gone.path))
            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
        }
    }

    @Test func aBillThatFailedToOpenOpensWhenSelectedAgain() async throws {
        try await withModel(bills: ["Notes"]) { model, root in
            let url = try #require(model.allBills.first).url
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
            model.selectedBill = url
            await model.documentSwitchSettled()
            #expect(model.document == nil)
            #expect(model.failure != nil)

            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            model.selectedBill = url
            await model.documentSwitchSettled()

            #expect(model.document?.text == "# Notes\n1")
        }
    }

    @Test func aBillThatFailedToOpenOpensByItselfOnceReadable() async throws {
        try await withModel(bills: ["Notes"]) { model, root in
            let url = try #require(model.allBills.first).url
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
            model.selectedBill = url
            await model.documentSwitchSettled()
            #expect(model.failure != nil)

            model.failure = nil
            await model.rescan()
            await model.documentSwitchSettled()
            #expect(model.document == nil)
            #expect(model.failure == nil, "\(model.failure?.message ?? "")")

            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            // 目录监听也会发起扫描，一次扫描可能被更新的那次取代。
            for _ in 0..<20 where model.document == nil {
                await model.rescan()
                await model.documentSwitchSettled()
            }

            #expect(model.document?.text == "# Notes\n1")
            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
        }
    }

    @Test func aForgottenFailedBillStaysClosed() async throws {
        try await withModel(bills: ["Notes"]) { model, root in
            let url = try #require(model.allBills.first).url
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
            model.selectedBill = url
            await model.documentSwitchSettled()

            model.failedBill = nil
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            await model.rescan()
            await model.documentSwitchSettled()

            #expect(model.document == nil)
        }
    }

    @Test func typingWhileTheOldBillIsBeingSavedIsNotLost() async throws {
        try await withModel(bills: ["Notes", "Paris"]) { model, _ in
            let notes = try await openBill("Notes", in: model)
            let notesURL = notes.url
            let paris = try #require(model.allBills.first { $0.title == "Paris" }).url
            let gate = WriteGate(url: notesURL)
            NSFileCoordinator.addFilePresenter(gate)
            defer {
                gate.release()
                NSFileCoordinator.removeFilePresenter(gate)
            }
            notes.edit("# Notes\n2") { Issue.record($0) }

            model.selectedBill = paris
            try await waitUntil { gate.isBlocking }
            notes.edit("# Notes\n3") { Issue.record($0) }
            gate.release()
            await model.documentSwitchSettled()

            #expect(try String(contentsOf: notesURL, encoding: .utf8) == "# Notes\n3")
            #expect(!notes.hasUnsavedEdits)
            #expect(model.document?.url.path == paris.path)
        }
    }

    enum RootChange: CaseIterable {
        case chooseRoot, useAppFolder
    }

    /// `useAppFolder` 打开的是宿主 app 的 Documents，这里只让模型扫描它。
    @Test(arguments: RootChange.allCases) func changingTheRootDeletesTheBillFirst(_ change: RootChange) async throws {
        try await withModel(bills: ["Notes", "Other/Kept"]) { model, root in
            let notes = root.appending(path: "Notes.sumfold")
            await model.trashBill(notes, title: "Notes").value
            #expect(FileManager.default.fileExists(atPath: notes.path))

            let expected: URL
            switch change {
            case .chooseRoot:
                expected = root.appending(path: "Other")
                try await model.chooseRoot(expected)
            case .useAppFolder:
                expected = .documentsDirectory
                model.useAppFolder()
                try await waitUntil { model.root == expected }
            }

            #expect(!FileManager.default.fileExists(atPath: notes.path))
            #expect(model.root?.path == expected.path)
            #expect(model.pendingTrash == nil)
            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
        }
    }

    /// 文件协调移动根目录后，没存的字要写到新位置。
    @Test func unsavedEditsFollowACoordinatedRootMove() async throws {
        try await withModel(bills: ["Notes"]) { model, root in
            let notes = try await openBill("Notes", in: model)
            let moved = root.deletingLastPathComponent().appending(path: root.lastPathComponent + "-moved")
            defer { try? FileManager.default.removeItem(at: moved) }
            notes.edit("# Notes\n2") { Issue.record($0) }

            var coordinationError: NSError?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(
                writingItemAt: root, options: .forMoving, writingItemAt: moved, options: .forReplacing,
                error: &coordinationError
            ) { from, to in
                do {
                    try FileManager.default.moveItem(at: from, to: to)
                    coordinator.item(at: from, didMoveTo: to)
                } catch {
                    Issue.record(error)
                }
            }
            #expect(coordinationError == nil)

            try await waitUntil { !notes.hasUnsavedEdits }

            #expect(model.document === notes)
            let saved = try String(contentsOf: moved.appending(path: "Notes.sumfold"), encoding: .utf8)
            #expect(saved == "# Notes\n2")
            #expect(model.failure == nil, "\(model.failure?.message ?? "")")
        }
    }

    private func openBill(_ title: String, in model: LibraryModel) async throws -> BillDocument {
        model.selectedBill = try #require(model.allBills.first { $0.title == title }).url
        await model.documentSwitchSettled()
        return try #require(model.document)
    }

    /// 模型自己发起的扫描会取代这里的扫描，`rescan()` 可能在列表更新前返回，所以重试。
    private func rescan(_ model: LibraryModel, until isUpdated: () -> Bool) async {
        for _ in 0..<20 where !isUpdated() { await model.rescan() }
        #expect(isUpdated())
    }

    private func withModel(bills: [String], _ body: (LibraryModel, URL) async throws -> Void) async throws {
        // 临时目录里的文件移不进废纸篓，要放在 Documents 下。
        let root = URL.documentsDirectory.appending(path: "LibraryModelTests-\(UUID().uuidString)")
        let suite = root.lastPathComponent
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        for bill in bills {
            let url = root.appending(path: bill + ".sumfold")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("# \(url.deletingPathExtension().lastPathComponent)\n1".utf8).write(to: url)
        }
        defaults.set(root.path, forKey: "LibraryRootPath")
        let model = LibraryModel(defaults: defaults)
        await rescan(model) { model.tree != nil }
        try await body(model, root)
        model.stopWatching()
    }
}
