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
