import SumfoldEngine
import SumfoldLibrary
import SwiftUI

enum BillViewMode: String {
    case list, gallery

    static let storageKey = "BillViewMode"
}

struct ListSettingsMenus: View {
    @Binding var settings: ListSettings

    var body: some View {
        let sort = settings.sort
        Menu("Sort By") {
            Picker("Sort By", selection: $settings.sort) {
                Text("Date Edited").tag(BillSort.modified)
                Text("Date Created").tag(BillSort.created)
                Text("Title").tag(BillSort.title)
                Text("Amount").tag(BillSort.amount)
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Order", selection: $settings.reversed) {
                switch sort {
                case .modified, .created:
                    Text("Newest First").tag(false)
                    Text("Oldest First").tag(true)
                case .title:
                    Text("Ascending").tag(false)
                    Text("Descending").tag(true)
                case .amount:
                    Text("Largest First").tag(false)
                    Text("Smallest First").tag(true)
                }
            }
            .pickerStyle(.inline)
        }
        Toggle("Group By Date", isOn: $settings.groupsByDate)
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

    var body: some View {
        Menu(String(appLocalized: "Move To"), systemImage: "folder") {
            if let tree = model.tree {
                ForEach(destinations(in: tree)) { folder in
                    Button(model.displayPath(of: folder.url)) { model.move(item, into: folder.url) }
                        .disabled(Library.isCurrentFolder(folder.url, of: item))
                }
            }
        }
    }

    /// iOS 只有上下文菜单，HIG 要求隐藏用不了的项；macOS 菜单栏里照惯例灰显。
    private func destinations(in tree: Folder) -> [Folder] {
        let all = Library.moveDestinations(for: item, in: tree)
        #if os(iOS)
            return all.filter { !Library.isCurrentFolder($0.url, of: item) }
        #else
            return all
        #endif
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

extension LibraryModel {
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
