import Foundation
import Security
import SumfoldLibrary
import Testing

struct APIKeyStoreTests {
    /// 测试读写真实的登录钥匙串，每次运行使用独立的 service。
    @Test func savesReadsOverwritesAndDeletes() throws {
        let service = "app.sumfold.SumfoldLibraryTests.\(UUID().uuidString)"
        let store = APIKeyStore(service: service, provider: .openExchangeRates)
        let crypto = APIKeyStore(service: service, provider: .coinMarketCap)
        defer { try? store.delete() }
        defer { try? crypto.delete() }

        #expect(try store.read() == nil)

        try store.save("first-key")
        #expect(try store.read() == "first-key")
        #expect(try crypto.read() == nil)
        try crypto.save("other-key")

        try store.save("second-key")
        #expect(try store.read() == "second-key")

        try store.delete()
        #expect(try store.read() == nil)
        #expect(try crypto.read() == "other-key")
        try store.delete()
    }

    @Test func errorCarriesTheSystemMessage() {
        #expect(KeychainError(status: errSecItemNotFound).systemMessage?.isEmpty == false)
    }
}
