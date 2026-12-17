import SwiftUI

/// 账单行第二行的说明：跨文件夹的列表显示所在文件夹，否则显示内容预览。
struct BillRowDetail: View {
    let showsFolder: Bool
    let folder: String
    let preview: String

    var body: some View {
        if showsFolder {
            // 不用 Label：列表行会给标签图标预留列宽，图标和文字隔得很开。
            HStack(spacing: 4) {
                Image(systemName: "folder")
                Text(folder)
            }
        } else {
            Text(preview)
        }
    }
}
