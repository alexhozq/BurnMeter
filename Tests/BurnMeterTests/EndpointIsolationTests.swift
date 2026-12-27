import Foundation
import Testing
@testable import BurnMeter

@MainActor
struct EndpointIsolationTests {
    @Test func legacyOverrideCannotUseOfficialCredential() async throws {
        let suite = UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var ds = QuotaProviderConfig.defaultDeepSeek
        ds.endpointURL = "https://proxy.invalid/balance"
        prefs.set(try JSONEncoder().encode([ds]), forKey: "quota.providers.v1")
        let store = QuotaStore(deepSeekLoader: { _ in
            Issue.record("Unexpected request with legacy credential")
            throw URLError(.cancelled)
        }, keyResolver: { (UUID().uuidString, .environment) }, providerKeyLoader: { _ in nil }, defaultsSuite: suite)
        store.refreshDeepSeek(force: true)
        _ = await store.testDeepSeek(urlString: ds.endpointURL, keyDraft: nil)
        _ = await store.testDeepSeek(urlString: "https://api.deepseek.com:8443/user/balance", keyDraft: nil)
        try await Task.sleep(for: .milliseconds(50))
    }

    @Test func failedReplacementKeepsSavedProvider() throws {
        let suite = UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let store = QuotaStore(keyResolver: { (nil, .none) }, providerKeyLoader: { _ in nil },
            providerKeySaver: { _, _ in false }, providerKeyDeleter: { _ in false }, defaultsSuite: suite)
        let initial = QuotaProviderConfig.makeCustom(name: "Test", isEnabled: false, endpointURL: "https://first.invalid")
        #expect(store.upsertCustomProvider(initial, apiKeyDraft: nil))
        let bytes = prefs.data(forKey: "quota.providers.v1")
        var changed = initial
        changed.endpointURL = "https://second.invalid"
        #expect(!store.upsertCustomProvider(changed, apiKeyDraft: UUID().uuidString))
        #expect(!store.clearProviderKey(providerID: initial.id))
        #expect(store.provider(id: initial.id) == initial)
        #expect(prefs.data(forKey: "quota.providers.v1") == bytes)
    }
}
