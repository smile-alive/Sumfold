import SumfoldEngine
import SwiftUI

enum KeyboardCurrencies {
    static let key = "KeyboardCurrencies"
    /// 系统地区的币种排第一，其余是外汇交易量靠前的币种，加上中文用户常用的港币。
    static let defaultValue: String = {
        let local = Locale.current.currency?.identifier
        let common = ["CNY", "USD", "EUR", "GBP", "JPY", "HKD"].filter { $0 != local }
        return ([local].compactMap { $0 } + common).joined(separator: ",")
    }()

    static func codes(_ stored: String) -> [String] {
        stored.split(separator: ",").map(String.init)
    }
}

struct KeyboardCurrencyPicker: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage(KeyboardCurrencies.key) private var stored = KeyboardCurrencies.defaultValue
    @State private var searchText = ""
    @Environment(\.locale) private var locale

    var body: some View {
        let selected = KeyboardCurrencies.codes(stored)
        let shown = selected.filter(matches)
        let others = model.rates.rates.keys.filter { !selected.contains($0) && matches($0) }.sorted()
        List {
            if searchText.isEmpty || !shown.isEmpty {
                toolbarSection(shown)
            }
            if !others.isEmpty {
                Section("All Currencies") {
                    ForEach(others, id: \.self) { code in
                        Button {
                            stored = (selected + [code]).joined(separator: ",")
                        } label: {
                            label(code)
                        }
                        .tint(.primary)
                    }
                }
            }
        }
        .overlay {
            if !searchText.isEmpty, shown.isEmpty, others.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .committedSearchable($searchText)
        .navigationTitle("Toolbar Currencies")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func toolbarSection(_ shown: [String]) -> some View {
        Section {
            ForEach(shown, id: \.self) { code in
                HStack {
                    label(code)
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                // 搜索时只列出部分行，拖动的下标对不上完整列表。
                .moveDisabled(!searchText.isEmpty)
            }
            .onMove(perform: move)
            .onDelete { offsets in remove(offsets.map { shown[$0] }) }
        } header: {
            Text("In Toolbar")
        } footer: {
            Text("Swipe left to remove. Touch and hold to reorder.")
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var codes = KeyboardCurrencies.codes(stored)
        codes.move(fromOffsets: source, toOffset: destination)
        stored = codes.joined(separator: ",")
    }

    private func matches(_ code: String) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        // 和系统搜索一样忽略大小写和变音符号。
        return query.isEmpty || code.localizedStandardContains(query) || name(code).localizedStandardContains(query)
    }

    private func name(_ code: String) -> String {
        locale.localizedString(forCurrencyCode: code) ?? code
    }

    private func remove(_ codes: [String]) {
        stored = KeyboardCurrencies.codes(stored).filter { !codes.contains($0) }.joined(separator: ",")
    }

    private func label(_ code: String) -> some View {
        HStack {
            Text(verbatim: "\(name(code)) (\(code))")
            Spacer()
            Text(verbatim: Calculator.keyboardMark(ofCurrency: code).text)
                .foregroundStyle(.secondary)
        }
    }
}
