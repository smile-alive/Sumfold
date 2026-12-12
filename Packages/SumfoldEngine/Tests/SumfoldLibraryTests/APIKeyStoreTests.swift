import Foundation
import Security
import SumfoldLibrary
import Testing

struct APIKeyStoreTests {
    /// 读写真实的登录钥匙串。每次运行用不同的 service，结束时删掉，不留下钥匙串项。
    @Test func savesReadsOverwritesAndDeletes() throws {
        let store = APIKeyStore(service: "app.sumfold.SumfoldLibraryTests.\(UUID().uuidString)")
        defer { try? store.delete() }

        #expect(try store.read() == nil)

        try store.save("first-key")
        #expect(try store.read() == "first-key")

        try store.save("second-key")
        #expect(try store.read() == "second-key")

        try store.delete()
        #expect(try store.read() == nil)
        try store.delete()
    }

    /// 包里只给系统的说明，界面文字由 app 拼。
    @Test func errorCarriesTheSystemMessage() {
        #expect(KeychainError(status: errSecItemNotFound).systemMessage?.isEmpty == false)
    }
}
