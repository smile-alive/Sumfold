import SumfoldEngine
import SwiftUI

enum KeyboardCurrencies {
    static let key = "KeyboardCurrencies"
    /// 外汇交易量靠前的币种，加上中文用户常用的港币。
    static let defaultValue = "CNY,USD,EUR,GBP,JPY,HKD"

    static func codes(_ stored: String) -> [String] {
        stored.split(separator: ",").map(String.init)
    }
}

struct KeyboardCurrencyPicker: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage(KeyboardCurrencies.key) private var stored = KeyboardCurrencies.defaultValue
    @State private var searchText = ""

    var body: some View {
        let selected = KeyboardCurrencies.codes(stored)
        let others = model.rates.rates.keys.filter { !selected.contains($0) && matches($0) }.sorted()
        List {
            Section {
                ForEach(selected.filter(matches), id: \.self) { code in
                    row(code, isSelected: true)
                        // 搜索时只列出部分行，拖动的下标对不上完整列表。
                        .moveDisabled(!searchText.isEmpty)
                }
                .onMove(perform: move)
            } header: {
                Text("In Toolbar")
            } footer: {
                Text("Touch and hold a currency, then drag to reorder.")
            }
            Section("All Currencies") {
                ForEach(others, id: \.self) { row($0, isSelected: false) }
            }
        }
        .searchable(text: $searchText)
        .navigationTitle("Toolbar Currencies")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var codes = KeyboardCurrencies.codes(stored)
        codes.move(fromOffsets: source, toOffset: destination)
        stored = codes.joined(separator: ",")
    }

    private func matches(_ code: String) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || code.localizedCaseInsensitiveContains(query)
            || name(code).localizedCaseInsensitiveContains(query)
    }

    private func name(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code) ?? code
    }

    private func row(_ code: String, isSelected: Bool) -> some View {
        Button {
            var codes = KeyboardCurrencies.codes(stored)
            if isSelected { codes.removeAll { $0 == code } } else { codes.append(code) }
            stored = codes.joined(separator: ",")
        } label: {
            HStack {
                Text(verbatim: "\(name(code)) (\(code))")
                Spacer()
                Text(verbatim: Calculator.keyboardMark(ofCurrency: code).text)
                    .foregroundStyle(.secondary)
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .tint(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
