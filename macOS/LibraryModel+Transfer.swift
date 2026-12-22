import AppKit
import SumfoldLibrary
import UniformTypeIdentifiers

extension LibraryModel {
    func importItems() {
        guard let root, let folder = targetFolder else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.sumfoldBill, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = String(appLocalized: "Import")
        guard panel.runModal() == .OK else { return }
        perform(String(appLocalized: "Couldn't Import")) { [self] in
            let result = Library.importItems(panel.urls, into: folder, libraryRoot: root)
            // 导入文件夹时保留选中项，文件夹内的第一份账单取决于排序。
            if let first = result.imported.first(where: { $0.pathExtension == Library.billExtension }) {
                selectedBill = first
            }
            if !result.failures.isEmpty {
                failure = Failure(
                    title: String(appLocalized: "Couldn't Import"),
                    message: result.failures.map { Self.message(for: $0.error) }.joined(separator: "\n"))
            }
        }
    }

    func exportItem(_ url: URL) {
        guard let root else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = String(appLocalized: "Export")
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        perform(String(appLocalized: "Couldn't Export"), on: url) {
            _ = try Library.export($0, to: destination, libraryRoot: root)
        }
    }
}
