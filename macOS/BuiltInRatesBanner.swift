import SumfoldEngine
import SumfoldLibrary
import SwiftUI

struct BuiltInRatesBanner: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let date = ExchangeRates.builtIn.timestamp.formatted(date: .abbreviated, time: .omitted)
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
            Text("Using built-in exchange rates (\(date)).")
            Spacer()
            Button("Rates Settings…") {
                model.settingsTab = .rates
                openSettings()
            }
            .controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
