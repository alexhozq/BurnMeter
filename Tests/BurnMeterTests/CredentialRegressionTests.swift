import Foundation
import Testing
@testable import BurnMeter

@MainActor
struct CredentialRegressionTests {
    @Test func unsafeEndpointNeverPersisted() throws {
        let suite = UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let marker = UUID().uuidString
        for url in ["https://a.invalid/?api_key=" + marker, "https://u:" + marker + "@a.invalid", "https://a.invalid/#" + marker] {
            #expect(!ProviderEndpointValidator.validate(url).isValid)
            let item = QuotaProviderConfig.makeCustom(name: "Test", isEnabled: false, endpointURL: url)
            let field = "quota.providers.v1"
            prefs.set(try JSONEncoder().encode([item]), forKey: field)
            let store = QuotaStore(keyResolver: { (nil, .none) }, defaultsSuite: suite)
            #expect(prefs.data(forKey: field)?.range(of: Data(marker.utf8)) == nil)
            #expect(!store.upsertCustomProvider(item, apiKeyDraft: nil))
        }
    }

    @Test func changedHostCannotReuseCredentials() async {
        let suite = UUID().uuidString
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        var keys = [String: String]()
        let store = QuotaStore(deepSeekLoader: { _ in
            Issue.record("Unexpected DeepSeek request")
            throw URLError(.cancelled)
        }, customLoader: { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            throw URLError(.cancelled)
        }, keyResolver: { (UUID().uuidString, .environment) },
           providerKeyLoader: { keys[$0] },
           providerKeySaver: { keys[$0] = $1; return true },
           providerKeyDeleter: { keys[$0] = nil; return true }, defaultsSuite: suite)
        _ = await store.testDeepSeek(urlString: "https://other.invalid/balance", keyDraft: nil)
        var item = QuotaProviderConfig.makeCustom(name: "Test", isEnabled: false, endpointURL: "https://first.invalid")
        #expect(store.upsertCustomProvider(item, apiKeyDraft: UUID().uuidString))
        item.endpointURL = "https://other.invalid"
        _ = await store.testCustomProvider(config: item, keyDraft: nil)
    }

    @Test func keychainFailuresPreserveConfig() {
        let suite = UUID().uuidString
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = QuotaStore(keyResolver: { (nil, .none) }, providerKeyLoader: { _ in nil },
            providerKeySaver: { _, _ in false }, providerKeyDeleter: { _ in false }, defaultsSuite: suite)
        let item = QuotaProviderConfig.makeCustom(name: "Test", isEnabled: false, endpointURL: "https://first.invalid")
        #expect(!store.upsertCustomProvider(item, apiKeyDraft: UUID().uuidString))
        #expect(store.provider(id: item.id) == nil)
        #expect(store.upsertCustomProvider(item, apiKeyDraft: nil))
        #expect(!store.clearProviderKey(providerID: QuotaProviderConfig.deepSeekID))
        store.deleteCustomProvider(id: item.id)
        #expect(store.provider(id: item.id) != nil)
    }
}

extension CredentialRegressionTests {
    @Test func legacyDeepSeekOverrideNeverReceivesOfficialKey() async throws {
        let suite = UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var legacy = QuotaProviderConfig.defaultDeepSeek
        legacy.endpointURL = "https://legacy.invalid/balance"
        legacy.isEnabled = true
        prefs.set(try JSONEncoder().encode([legacy]), forKey: "quota.providers.v1")
        let store = QuotaStore(deepSeekLoader: { request in
            if request.url?.host != "api.deepseek.com" {
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            }
            throw URLError(.cancelled)
        }, keyResolver: { (UUID().uuidString, .environment) },
           providerKeyLoader: { _ in nil }, providerKeySaver: { _, _ in false },
           providerKeyDeleter: { _ in false }, defaultsSuite: suite)
        store.refreshDeepSeek(force: true)
        for _ in 0..<100 where store.deepSeekBusy {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!store.deepSeekBusy)
    }

    @Test func failedReplacementPreservesSavedEndpointAfterRestart() throws {
        let suite = UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var keys = [String: String]()
        var writable = true
        func loadStore() -> QuotaStore {
            QuotaStore(keyResolver: { (nil, .none) }, providerKeyLoader: { keys[$0] },
                       providerKeySaver: { id, value in
                           guard writable else { return false }
                           keys[id] = value
                           return true
                       }, providerKeyDeleter: { _ in false }, defaultsSuite: suite)
        }
        let store = loadStore()
        let original = QuotaProviderConfig.makeCustom(name: "Test", isEnabled: false, endpointURL: "https://first.invalid/balance")
        try #require(store.upsertCustomProvider(original, apiKeyDraft: UUID().uuidString))
        let savedKeys = keys
        writable = false
        var replacement = original
        replacement.endpointURL = "https://second.invalid/balance"
        #expect(!store.upsertCustomProvider(replacement, apiKeyDraft: UUID().uuidString))
        #expect(store.provider(id: original.id)?.endpointURL == original.endpointURL)
        #expect(loadStore().provider(id: original.id)?.endpointURL == original.endpointURL)
        let unchanged = keys == savedKeys
        #expect(unchanged)
    }
}
