import Foundation
import Security

/// Per-provider isolated macOS Keychain storage.
/// DeepSeek continues to use its existing legacy service/account (`com.burnmeter.deepseek` / `api-key`)
/// so existing users keep their saved credential seamlessly.
enum ProviderKeychain {
    private static let servicePrefix = "com.burnmeter.provider"

    static func load(providerID: String) -> String? {
        if providerID == QuotaProviderConfig.deepSeekID {
            return DeepSeekKeychain.load()
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servicePrefix,
            kSecAttrAccount as String: providerID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return nil
        }
        return key
    }

    @discardableResult
    static func save(providerID: String, key: String) -> Bool {
        if providerID == QuotaProviderConfig.deepSeekID {
            return DeepSeekKeychain.save(key)
        }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !providerID.isEmpty, !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return false
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servicePrefix,
            kSecAttrAccount as String: providerID,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery.merge(attributes) { _, new in new }
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    @discardableResult
    static func delete(providerID: String) -> Bool {
        if providerID == QuotaProviderConfig.deepSeekID {
            return DeepSeekKeychain.delete()
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servicePrefix,
            kSecAttrAccount as String: providerID,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum CustomBalanceClient {
    static let defaultTimeout: TimeInterval = 10
    static let defaultRateLimitBackoff: TimeInterval = 120

    typealias DataLoader = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static func makeRequest(url: URL, apiKey: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = defaultTimeout
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func fetchBalance(
        config: QuotaProviderConfig,
        apiKey: String?,
        now: Date = Date(),
        loader: DataLoader = { request in try await BalanceTransport.data(for: request) }
    ) async -> Result<CustomBalanceSnapshot, ProviderFetchError> {
        let validation = ProviderEndpointValidator.validate(config.endpointURL)
        guard case .valid(let url) = validation else {
            return .failure(.invalidURL(validation.errorMessage ?? "接口地址无效"))
        }

        let request = makeRequest(url: url, apiKey: apiKey)
        do {
            let (data, response) = try await loader(request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            switch http.statusCode {
            case 200...299:
                return CustomBalanceParser.parse(
                    data: data,
                    providerID: config.id,
                    keyPath: config.jsonKeyPath,
                    unit: config.unit,
                    divisor: config.divisor,
                    at: now
                )
            case 401, 403:
                return .failure(.invalidKey)
            case 402:
                return .failure(.insufficientBalance)
            case 429:
                let retryAfter = DeepSeekBalanceClient.parseRetryAfter(
                    http.value(forHTTPHeaderField: "Retry-After"),
                    now: now
                )
                return .failure(.rateLimited(retryAfter: retryAfter))
            case 500, 502, 503, 504:
                return .failure(.serverUnavailable)
            default:
                return .failure(.networkFailure)
            }
        } catch {
            return .failure(.networkFailure)
        }
    }
}
