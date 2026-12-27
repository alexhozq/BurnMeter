import Foundation
import Security

enum DeepSeekFetchError: Error, Equatable, Sendable {
    case missingKey
    case invalidKey
    case insufficientBalance
    case rateLimited(retryAfter: TimeInterval?)
    case serverUnavailable
    case networkFailure
    case invalidResponse

    var userMessage: String {
        switch self {
        case .missingKey: return "未配置 API Key"
        case .invalidKey: return "密钥无效"
        case .insufficientBalance: return "余额不足"
        case .rateLimited: return "请求受限"
        case .serverUnavailable: return "服务暂不可用"
        case .networkFailure: return "无法连接"
        case .invalidResponse: return "数据异常"
        }
    }

    /// Short suffix displayed next to the retained timestamp per M7 UI spec §2.2(E).
    var staleTimestampTag: String {
        switch self {
        case .rateLimited: return "请求受限"
        case .serverUnavailable: return "暂不可用"
        case .networkFailure: return "离线"
        case .invalidResponse: return "数据异常"
        case .invalidKey: return "密钥无效"
        case .insufficientBalance: return "余额不足"
        case .missingKey: return "未配置"
        }
    }

    var shouldClearCachedSnapshot: Bool {
        switch self {
        case .missingKey, .invalidKey, .insufficientBalance:
            return true
        case .rateLimited, .serverUnavailable, .networkFailure, .invalidResponse:
            return false
        }
    }

    var isInvalidKey: Bool {
        self == .invalidKey
    }
}

enum DeepSeekKeychain {
    private static let service = "com.burnmeter.deepseek"
    private static let account = "api-key"

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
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
    static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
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
    static func delete() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum DeepSeekBalanceClient {
    static let endpoint = URL(string: "https://api.deepseek.com/user/balance")!
    static let defaultTimeout: TimeInterval = 10
    static let defaultRateLimitBackoff: TimeInterval = 120

    typealias DataLoader = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Strictly limited to Keychain > DEEPSEEK_API_KEY env var. Never reads other apps' private DBs.
    static func resolveKey() -> (key: String?, source: DeepSeekKeySource) {
        if let kc = DeepSeekKeychain.load(), !kc.isEmpty {
            return (kc, .keychain)
        }
        if let env = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !env.isEmpty {
            return (env, .environment)
        }
        return (nil, .none)
    }

    static func makeRequest(apiKey: String, endpointURL: URL = endpoint) -> URLRequest {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.timeoutInterval = defaultTimeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func fetchBalance(
        apiKey: String,
        endpointURL: URL = endpoint,
        now: Date = Date(),
        loader: DataLoader = { request in try await BalanceTransport.data(for: request) }
    ) async -> Result<DeepSeekBalanceSnapshot, DeepSeekFetchError> {
        let request = makeRequest(apiKey: apiKey, endpointURL: endpointURL)
        do {
            let (data, response) = try await loader(request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            switch http.statusCode {
            case 200...299:
                guard let snapshot = DeepSeekBalanceParser.parse(data, at: now) else {
                    return .failure(.invalidResponse)
                }
                return .success(snapshot)
            case 401, 403:
                return .failure(.invalidKey)
            case 402:
                return .failure(.insufficientBalance)
            case 429:
                let retryAfter = parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"), now: now)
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

    static func parseRetryAfter(_ header: String?, now: Date = Date()) -> TimeInterval? {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(raw), seconds.isFinite, seconds > 0 {
            return seconds
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        if let targetDate = formatter.date(from: raw) {
            let delta = targetDate.timeIntervalSince(now)
            return delta > 0 ? delta : nil
        }
        return nil
    }
}
