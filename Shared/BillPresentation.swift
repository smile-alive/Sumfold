import SumfoldEngine
import SumfoldLibrary
import SwiftUI

enum BillViewMode: String {
    case list, gallery

    static let storageKey = "BillViewMode"
}

/// 工具栏的「显示选项」和菜单栏的「显示」共用。菜单栏拿不到视图环境，所以模型显式传入，文字用 appLocalized 取。
struct ViewOptionsMenu: View {
    @Bindable var model: LibraryModel
    @AppStorage(BillViewMode.storageKey) private var viewMode = BillViewMode.list

    var body: some View {
        Picker(String(appLocalized: "View"), selection: $viewMode) {
            Label(String(appLocalized: "View as List"), systemImage: "list.bullet").tag(BillViewMode.list)
            Label(String(appLocalized: "View as Gallery"), systemImage: "square.grid.2x2").tag(BillViewMode.gallery)
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        ListSettingsMenus(settings: $model.listSettings)
    }
}

private struct ListSettingsMenus: View {
    @Binding var settings: ListSettings

    var body: some View {
        let sort = settings.sort
        Menu(String(appLocalized: "Sort By")) {
            Picker(String(appLocalized: "Sort By"), selection: $settings.sort) {
                Text(String(appLocalized: "Date Edited")).tag(BillSort.modified)
                Text(String(appLocalized: "Date Created")).tag(BillSort.created)
                Text(String(appLocalized: "Title")).tag(BillSort.title)
                Text(String(appLocalized: "Amount")).tag(BillSort.amount)
            }
            .pickerStyle(.inline)
            Divider()
            Picker(String(appLocalized: "Order"), selection: $settings.reversed) {
                switch sort {
                case .modified, .created:
                    Text(String(appLocalized: "Newest First")).tag(false)
                    Text(String(appLocalized: "Oldest First")).tag(true)
                case .title:
                    Text(String(appLocalized: "Ascending")).tag(false)
                    Text(String(appLocalized: "Descending")).tag(true)
                case .amount:
                    Text(String(appLocalized: "Largest First")).tag(false)
                    Text(String(appLocalized: "Smallest First")).tag(true)
                }
            }
            .pickerStyle(.inline)
        }
        Toggle(String(appLocalized: "Group By Date"), isOn: $settings.groupsByDate)
            .disabled(!sort.groupsByDate)
    }
}

struct RowStyle {
    var sort: BillSort
    var showsFolder: Bool

    func date(of bill: Bill) -> String {
        let date = sort.date(of: bill)
        let today = Calendar.current.isDateInToday(date)
        return date.formatted(
            Date.FormatStyle(date: today ? .omitted : .numeric, time: today ? .shortened : .omitted)
                .locale(AppLanguage.shared.locale))
    }
}

struct NotDownloadedLabel: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "icloud.and.arrow.down")
                .accessibilityHidden(true)
            Text("Not Downloaded")
        }
    }
}

extension DateGroup {
    var title: String {
        switch self {
        case .today: String(appLocalized: "Today")
        case .yesterday: String(appLocalized: "Yesterday")
        case .previous7Days: String(appLocalized: "Previous 7 Days")
        case .previous30Days: String(appLocalized: "Previous 30 Days")
        case .month(let month): AppLanguage.shared.locale.calendar.standaloneMonthSymbols[month - 1]
        case .year(let year):
            Calendar.current.date(from: DateComponents(year: year)).map {
                $0.formatted(.dateTime.year().locale(AppLanguage.shared.locale))
            } ?? "\(year)"
        }
    }
}

/// 菜单栏拿不到视图环境里的模型，调用方需显式传入。
struct MoveToMenu: View {
    let model: LibraryModel
    let item: URL
    /// 菜单栏灰显用不了的项，上下文菜单隐藏它们。
    var isInMenuBar = false

    var body: some View {
        let folders = destinations
        if !folders.isEmpty {
            Menu(String(appLocalized: "Move To"), systemImage: "folder") {
                ForEach(folders) { folder in
                    Button(model.displayPath(of: folder.url)) { model.move(item, into: folder.url) }
                        .disabled(Library.isCurrentFolder(folder.url, of: item))
                }
            }
        }
    }

    private var destinations: [Folder] {
        guard let tree = model.tree else { return [] }
        let all = Library.moveDestinations(for: item, in: tree)
        return isInMenuBar ? all : all.filter { !Library.isCurrentFolder($0.url, of: item) }
    }
}

/// 分享时才保存并取路径，确保分享的是最新内容。保存失败时分享失败，不发出旧文件。
struct BillShare: Transferable {
    let resolve: @MainActor @Sendable () async throws -> URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .sumfoldBill) { share in
            SentTransferredFile(try await share.resolve())
        }
    }
}

extension Folder {
    /// OutlineGroup 用 nil 区分叶节点和空文件夹。
    var subfolders: [Folder]? { folders.isEmpty ? nil : folders }
}

extension LibraryModel {
    func folderName(_ url: URL) -> String {
        folder(at: url)?.name ?? url.lastPathComponent
    }

    /// nil 表示「全部账单」。
    var selectedFolderName: String? { selectedFolder.map(folderName) }

    func share(of bill: URL) -> BillShare {
        BillShare { [self] in
            guard await saveDocument() else { throw CocoaError(.fileWriteUnknown) }
            // 保存可能按标题改名，要在保存之后取路径。
            return document?.currentURL(of: bill) ?? bill
        }
    }
}

extension LineIssue {
    var hint: String {
        switch self {
        case .cannotCalculate: String(appLocalized: "Can't calculate")
        case .nameIsReserved(let name): String(appLocalized: "\"\(name)\" is reserved")
        case .nameStartsWithDigit: String(appLocalized: "Names can't start with a digit")
        case .unknownWord(let word): String(appLocalized: "Unknown \"\(word)\"")
        case .sumMixesNumbers(let line):
            String(appLocalized: "Line \(line) has no currency and can't be added to amounts")
        }
    }
}
