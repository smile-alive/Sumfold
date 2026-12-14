import SwiftUI

/// 画廊为空时的插图：一叠错开的空白账单卡片。
struct EmptyCardStack: View {
    var body: some View {
        ZStack {
            card.rotationEffect(.degrees(-8)).opacity(0.55)
            card.rotationEffect(.degrees(7)).opacity(0.75)
            card
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        line(70)
                        line(100)
                        line(84)
                        Capsule().fill(.tint.opacity(0.2)).frame(width: 46, height: 5)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                }
                .shadow(color: .black.opacity(0.08), radius: 6, y: 4)
                .offset(y: 4)
        }
        .frame(width: 200, height: 130)
        .accessibilityHidden(true)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.background)
            .strokeBorder(.separator)
            .frame(width: 140, height: 105)
    }

    private func line(_ width: CGFloat) -> some View {
        Capsule().fill(.quaternary).frame(width: width, height: 5)
    }
}

struct EmptyBillMessage: View {
    @Environment(LibraryModel.self) private var model
    /// nil 表示「全部账单」。
    let folderName: String?

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Group {
                    if let folderName {
                        Text("No bills in “\(folderName)” yet")
                    } else {
                        Text("No bills yet")
                    }
                }
                .font(.headline)
                Text("New bills will appear here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            #if os(macOS)
                Button {
                    model.newBill()
                } label: {
                    HStack(spacing: 6) {
                        Label("New Bill", systemImage: "plus")
                        // 快捷键由菜单里的「新建账单」提供，这里只做提示。
                        Text(verbatim: "⌘N").foregroundStyle(.tertiary)
                    }
                }
            #elseif os(iOS)
                Button {
                    model.newBill()
                } label: {
                    // 不用 Label：列表行会给标签图标预留列宽，图标和文字隔得比画廊里开。
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                        Text("New Bill")
                    }
                }
                .buttonStyle(.glassProminent)
            #endif
        }
        .padding(.horizontal, 24)
    }
}
