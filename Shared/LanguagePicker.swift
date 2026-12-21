import SwiftUI

struct LanguagePicker: View {
    var body: some View {
        @Bindable var language = AppLanguage.shared
        Picker(selection: $language.selection) {
            Text("System").tag(AppLanguage.Choice.system)
            Text(verbatim: "English").tag(AppLanguage.Choice.english)
            Text(verbatim: "简体中文").tag(AppLanguage.Choice.simplifiedChinese)
            Text(verbatim: "繁體中文").tag(AppLanguage.Choice.traditionalChinese)
        } label: {
            Text("Language")
        }
    }
}
