import Foundation
import Testing
@testable import BurnMeter

@Suite("QuotaProviderConfig & Custom Endpoint Tests")
struct QuotaProviderConfigTests {
    @Test("URL validator enforces HTTPS except localhost and 127.0.0.1")
    func urlValidation() {
        #expect(ProviderEndpointValidator.validate("https://api.deepseek.com/user/balance").isValid)
        #expect(ProviderEndpointValidator.validate("https://openrouter.ai/api/v1/credits").isValid)
        #expect(ProviderEndpointValidator.validate("http://127.0.0.1:8080/balance").isValid)
        #expect(ProviderEndpointValidator.validate("http://localhost:3000/v1/quota").isValid)

        #expect(!ProviderEndpointValidator.validate("http://api.example.com/balance").isValid)
        #expect(!ProviderEndpointValidator.validate("http://192.168.1.10/balance").isValid)
        #expect(!ProviderEndpointValidator.validate("ftp://example.com/balance").isValid)
        #expect(!ProviderEndpointValidator.validate("   ").isValid)
        #expect(!ProviderEndpointValidator.validate("not-a-url").isValid)
    }

    @Test("CustomBalanceParser traverses dot-paths, scales divisors, and rejects booleans/bad fields")
    func customJSONParsing() {
        let now = Date(timeIntervalSince1970: 1_798_272_000)

        let flatJSON = Data(#"{"total_balance": "1250"}"#.utf8)
        let flatResult = CustomBalanceParser.parse(
            data: flatJSON,
            providerID: "custom-1",
            keyPath: "total_balance",
            unit: .cny,
            divisor: 100,
            at: now
        )
        guard case .success(let flatSnap) = flatResult else {
            Issue.record("Expected success for flatJSON")
            return
        }
        #expect(flatSnap.rawString == "1250")
        #expect(flatSnap.scaledValue == 12.5)
        #expect(flatSnap.formattedValue == "¥12.50")

        let nestedJSON = Data(#"{"data":{"wallet":{"remaining": 4200000}}}"#.utf8)
        let nestedResult = CustomBalanceParser.parse(
            data: nestedJSON,
            providerID: "custom-2",
            keyPath: "data.wallet.remaining",
            unit: .usd,
            divisor: 1_000_000,
            at: now
        )
        guard case .success(let nestedSnap) = nestedResult else {
            Issue.record("Expected success for nestedJSON")
            return
        }
        #expect(nestedSnap.scaledValue == 4.2)
        #expect(nestedSnap.formattedValue == "$4.20")

        let boolJSON = Data(#"{"total_balance": true}"#.utf8)
        let boolResult = CustomBalanceParser.parse(
            data: boolJSON,
            providerID: "custom-3",
            keyPath: "total_balance",
            unit: .credits,
            divisor: 1,
            at: now
        )
        #expect(boolResult == .failure(.invalidNumber))

        let missingResult = CustomBalanceParser.parse(
            data: nestedJSON,
            providerID: "custom-4",
            keyPath: "data.missing",
            unit: .tokens,
            divisor: 1,
            at: now
        )
        #expect(missingResult == .failure(.missingField("data.missing")))

        let badDivisor = CustomBalanceParser.parse(
            data: flatJSON,
            providerID: "custom-5",
            keyPath: "total_balance",
            unit: .cny,
            divisor: 0,
            at: now
        )
        #expect(badDivisor == .failure(.invalidDivisor))
    }

    @Test("CustomBalanceSnapshot formats all supported units cleanly")
    func unitFormatting() {
        #expect(CustomBalanceSnapshot.format(value: 12.5, unit: .cny) == "¥12.50")
        #expect(CustomBalanceSnapshot.format(value: 3.14159, unit: .usd) == "$3.14")
        #expect(CustomBalanceSnapshot.format(value: 1500, unit: .credits) == "1,500 Credits")
        #expect(CustomBalanceSnapshot.format(value: 2_500_000, unit: .tokens) == "2.5M tokens")
        #expect(CustomBalanceSnapshot.format(value: 0, unit: .tokens) == "0 tokens")
    }

    @Test("QuotaProviderConfig normalizes built-ins and stores no secret keys in JSON")
    func configNormalizationAndNoSecrets() throws {
        let custom = QuotaProviderConfig.makeCustom(
            id: "custom-openrouter",
            name: "OpenRouter",
            isEnabled: true,
            endpointURL: "https://openrouter.ai/api/v1/credits",
            jsonKeyPath: "data.total_credits",
            unit: .usd,
            divisor: 1
        )
        let normalized = QuotaProviderConfig.normalize([custom])
        #expect(normalized.map(\.id) == [
            QuotaProviderConfig.antigravityID,
            QuotaProviderConfig.codexID,
            QuotaProviderConfig.deepSeekID,
            "custom-openrouter",
        ])

        let encoded = try JSONEncoder().encode(normalized)
        let jsonString = String(data: encoded, encoding: .utf8) ?? ""
        #expect(!jsonString.contains("sk-"))
        #expect(!jsonString.contains("apiKey"))
        #expect(!jsonString.contains("authorization"))
    }

    @Test("CustomBalanceClient handles HTTP error matrix, optional auth header, and zero key leakage")
    func customClientHTTPMatrix() async {
        let secretKey = "sk-super-secret-do-not-leak"
        let config = QuotaProviderConfig.makeCustom(
            id: "custom-test",
            name: "Test",
            endpointURL: "https://api.example.com/balance",
            jsonKeyPath: "data.remaining",
            unit: .cny,
            divisor: 100
        )

        let noAuthReq = CustomBalanceClient.makeRequest(url: URL(string: config.endpointURL)!, apiKey: nil)
        #expect(noAuthReq.value(forHTTPHeaderField: "Authorization") == nil)

        let authReq = CustomBalanceClient.makeRequest(url: URL(string: config.endpointURL)!, apiKey: secretKey)
        #expect(authReq.value(forHTTPHeaderField: "Authorization") == "Bearer \(secretKey)")

        let unauthorized = await CustomBalanceClient.fetchBalance(
            config: config,
            apiKey: secretKey,
            loader: { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"error":"unauthorized"}"#.utf8), resp)
            }
        )
        #expect(unauthorized == .failure(.invalidKey))
        if case .failure(let err) = unauthorized {
            #expect(!err.userMessage.contains(secretKey))
        }

        let insecureConfig = QuotaProviderConfig.makeCustom(
            id: "custom-http",
            name: "Insecure",
            endpointURL: "http://evil.example.com/balance",
            jsonKeyPath: "balance",
            unit: .usd,
            divisor: 1
        )
        let blocked = await CustomBalanceClient.fetchBalance(
            config: insecureConfig,
            apiKey: secretKey,
            loader: { _ in
                Issue.record("Should never invoke network loader for insecure http:// URL")
                throw URLError(.badURL)
            }
        )
        if case .failure(.invalidURL) = blocked {
            // expected
        } else {
            Issue.record("Expected invalidURL for insecure http:// endpoint")
        }
    }

    @MainActor
    @Test("QuotaStore enforces disabled zero-request, custom CRUD, keychain delete, and preview message")
    func storeDisabledAndCRUD() async {
        let suiteName = "com.burnmeter.tests.providers.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func increment() {
                lock.lock()
                value += 1
                lock.unlock()
            }
            func get() -> Int {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }

        var keychainMemory: [String: String] = [:]
        let deepSeekRequests = Counter()
        let customRequests = Counter()

        let store = QuotaStore(
            codexReader: CodexQuotaReader(
                root: FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID().uuidString)"),
                defaultsSuite: suiteName,
                liveReader: { _ in nil }
            ),
            deepSeekLoader: { req in
                deepSeekRequests.increment()
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"50.00","granted_balance":"0.00","topped_up_balance":"50.00"}]}"#.utf8), resp)
            },
            customLoader: { req in
                customRequests.increment()
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"data":{"remaining":1250}}"#.utf8), resp)
            },
            keyResolver: { ("sk-ds-test", .keychain) },
            providerKeyLoader: { keychainMemory[$0] },
            providerKeySaver: { id, key in
                keychainMemory[id] = key
                return true
            },
            providerKeyDeleter: { id in
                keychainMemory.removeValue(forKey: id)
                return true
            },
            defaultsSuite: suiteName
        )

        // Disable DeepSeek -> zero network requests even on force refresh
        if var ds = store.provider(id: QuotaProviderConfig.deepSeekID) {
            ds.isEnabled = false
            store.updateProvider(ds)
        }
        store.refreshDeepSeek(force: true)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(deepSeekRequests.get() == 0)

        // Upsert custom provider with key -> saves key in isolated keychain
        let custom = QuotaProviderConfig.makeCustom(
            id: "custom-or",
            name: "OpenRouter",
            isEnabled: false,
            endpointURL: "https://openrouter.ai/api/v1/credits",
            jsonKeyPath: "data.remaining",
            unit: .cny,
            divisor: 100
        )
        store.upsertCustomProvider(custom, apiKeyDraft: "sk-or-123")
        #expect(keychainMemory[custom.keyAccount] == "sk-or-123")
        #expect(store.providerKeySource(for: "custom-or") == .keychain)

        // Disabled custom provider -> zero network requests
        store.refreshCustom(providerID: "custom-or", force: true)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(customRequests.get() == 0)

        // Connection test returns both formatted preview and raw value
        let testResult = await store.testCustomProvider(config: custom, keyDraft: nil)
        #expect(testResult.isSuccess)
        #expect(testResult.message.contains("¥12.50"))
        #expect(testResult.message.contains("1250"))
        #expect(customRequests.get() == 1)

        // Deleting custom provider removes Keychain entry as well
        store.deleteCustomProvider(id: "custom-or")
        #expect(keychainMemory[custom.keyAccount] == nil)
        #expect(store.provider(id: "custom-or") == nil)
    }
}
