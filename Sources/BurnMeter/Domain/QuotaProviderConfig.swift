import Foundation

enum ProviderKind: String, Codable, Equatable, Sendable {
    case antigravityCLI = "antigravity_cli"
    case codexCLI = "codex_cli"
    case deepSeekAPI = "deepseek_api"
    case customJSONAPI = "custom_json_api"
}

enum CustomBalanceUnit: String, CaseIterable, Codable, Identifiable, Sendable {
    case cny = "CNY"
    case usd = "USD"
    case credits = "Credits"
    case tokens = "Tokens"

    var id: String { rawValue }

    var displayLabel: String {
        switch self {
        case .cny: return "CNY (¥)"
        case .usd: return "USD ($)"
        case .credits: return "Credits"
        case .tokens: return "Tokens"
        }
    }
}

enum ProviderURLValidationResult: Equatable, Sendable {
    case valid(URL)
    case invalid(String)

    var url: URL? {
        if case .valid(let url) = self { return url }
        return nil
    }

    var errorMessage: String? {
        if case .invalid(let message) = self { return message }
        return nil
    }

    var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}

enum ProviderEndpointValidator {
    static func validate(_ rawURL: String) -> ProviderURLValidationResult {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .invalid("请填写接口地址")
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty,
              let url = components.url else {
            return .invalid("接口地址格式无效")
        }

        guard components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            return .invalid("地址不可含账号、密码、查询参数或片段，请单独填写密钥")
        }
        if scheme == "https" {
            return .valid(url)
        }
        if scheme == "http" && (host == "127.0.0.1" || host == "localhost") {
            return .valid(url)
        }
        if scheme == "http" {
            return .invalid("仅支持 https://（本地 127.0.0.1 / localhost 除外）")
        }
        return .invalid("不支持的协议，请使用 https://")
    }
}

/// Non-sensitive configuration persisted to UserDefaults.
/// API keys are NEVER stored in this struct; they live in macOS Keychain isolated by `id`.
struct QuotaProviderConfig: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: ProviderKind
    var name: String
    var isEnabled: Bool
    var endpointURL: String
    var cliPath: String
    var sessionsDir: String
    var jsonKeyPath: String
    var unit: CustomBalanceUnit
    var divisor: Double

    static let antigravityID = "antigravity"
    static let codexID = "codex"
    static let deepSeekID = "deepseek"
    static let defaultDeepSeekEndpoint = "https://api.deepseek.com/user/balance"

    static let defaultAntigravity = QuotaProviderConfig(
        id: antigravityID,
        kind: .antigravityCLI,
        name: "Antigravity",
        isEnabled: true,
        endpointURL: "",
        cliPath: "",
        sessionsDir: "",
        jsonKeyPath: "",
        unit: .tokens,
        divisor: 1
    )

    static let defaultCodex = QuotaProviderConfig(
        id: codexID,
        kind: .codexCLI,
        name: "Codex",
        isEnabled: true,
        endpointURL: "",
        cliPath: "",
        sessionsDir: "",
        jsonKeyPath: "",
        unit: .tokens,
        divisor: 1
    )

    static let defaultDeepSeek = QuotaProviderConfig(
        id: deepSeekID,
        kind: .deepSeekAPI,
        name: "DeepSeek",
        isEnabled: true,
        endpointURL: defaultDeepSeekEndpoint,
        cliPath: "",
        sessionsDir: "",
        jsonKeyPath: "",
        unit: .cny,
        divisor: 1
    )

    static let builtInDefaults: [QuotaProviderConfig] = [
        .defaultAntigravity,
        .defaultCodex,
        .defaultDeepSeek,
    ]

    static func makeCustom(
        id: String = "custom-\(UUID().uuidString.lowercased())",
        name: String = "",
        isEnabled: Bool = true,
        endpointURL: String = "",
        jsonKeyPath: String = "total_balance",
        unit: CustomBalanceUnit = .cny,
        divisor: Double = 1
    ) -> QuotaProviderConfig {
        QuotaProviderConfig(
            id: id,
            kind: .customJSONAPI,
            name: name,
            isEnabled: isEnabled,
            endpointURL: endpointURL,
            cliPath: "",
            sessionsDir: "",
            jsonKeyPath: jsonKeyPath,
            unit: unit,
            divisor: divisor
        )
    }

    var isBuiltIn: Bool {
        kind != .customJSONAPI
    }

    var trimmedCLIPath: String? {
        let trimmed = cliPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var trimmedSessionsDir: String? {
        let trimmed = sessionsDir.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var effectiveEndpointURLString: String {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .deepSeekAPI && trimmed.isEmpty {
            return Self.defaultDeepSeekEndpoint
        }
        return trimmed
    }

    var isDeepSeekURLCustomized: Bool {
        guard kind == .deepSeekAPI else { return false }
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != Self.defaultDeepSeekEndpoint
    }

    /// Normalizes a decoded list so built-in providers always exist in canonical order,
    /// followed by custom providers with non-empty IDs.
    static func normalize(_ raw: [QuotaProviderConfig]) -> [QuotaProviderConfig] {
        var byID: [String: QuotaProviderConfig] = [:]
        var customList: [QuotaProviderConfig] = []

        for var item in raw {
            if let builtin = builtInDefaults.first(where: { $0.id == item.id }) {
                guard item.kind == builtin.kind else { continue }
            } else if item.isBuiltIn { continue }
            if item.kind == .customJSONAPI || item.kind == .deepSeekAPI {
                if !ProviderEndpointValidator.validate(item.effectiveEndpointURLString).isValid {
                    item.endpointURL = ""
                    item.isEnabled = false
                }
            } else { item.endpointURL = "" }
            if item.id.isEmpty || item.id.contains("|") { continue }
            if item.isBuiltIn {
                byID[item.id] = item
            } else if !customList.contains(where: { $0.id == item.id }) {
                customList.append(item)
            }
        }

        var ag = byID[antigravityID] ?? .defaultAntigravity
        ag.id = antigravityID
        ag.kind = .antigravityCLI
        ag.name = "Antigravity"

        var codex = byID[codexID] ?? .defaultCodex
        codex.id = codexID
        codex.kind = .codexCLI
        codex.name = "Codex"

        var deepSeek = byID[deepSeekID] ?? .defaultDeepSeek
        deepSeek.id = deepSeekID
        deepSeek.kind = .deepSeekAPI
        deepSeek.name = "DeepSeek"
        if deepSeek.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            deepSeek.endpointURL = defaultDeepSeekEndpoint
        }

        return [ag, codex, deepSeek] + customList
    }
}

enum ProviderFetchError: Error, Equatable, Sendable {
    case invalidURL(String)
    case missingKey
    case invalidKey
    case insufficientBalance
    case rateLimited(retryAfter: TimeInterval?)
    case serverUnavailable
    case networkFailure
    case invalidResponse
    case missingField(String)
    case invalidNumber
    case invalidDivisor

    var userMessage: String {
        switch self {
        case .invalidURL(let msg): return msg
        case .missingKey: return "未配置 API Key"
        case .invalidKey: return "401 密钥无效"
        case .insufficientBalance: return "余额不足"
        case .rateLimited: return "请求受限"
        case .serverUnavailable: return "服务暂不可用"
        case .networkFailure: return "无法连接"
        case .invalidResponse: return "响应异常"
        case .missingField(let path): return "未找到字段 \(path)"
        case .invalidNumber: return "字段非有效数字"
        case .invalidDivisor: return "除以系数需大于 0"
        }
    }

    var staleTimestampTag: String {
        switch self {
        case .invalidKey: return "密钥无效"
        case .rateLimited: return "请求受限"
        case .serverUnavailable: return "暂不可用"
        case .networkFailure: return "离线"
        case .missingField, .invalidNumber, .invalidResponse, .invalidDivisor, .invalidURL:
            return "数据异常"
        case .insufficientBalance: return "余额不足"
        case .missingKey: return "未配置"
        }
    }

    var shouldClearCachedSnapshot: Bool {
        switch self {
        case .missingKey, .invalidKey, .insufficientBalance:
            return true
        default:
            return false
        }
    }
}

struct CustomBalanceSnapshot: Equatable, Sendable {
    let providerID: String
    let rawString: String
    let rawValue: Double
    let scaledValue: Double
    let unit: CustomBalanceUnit
    let updated: Date

    var formattedValue: String {
        Self.format(value: scaledValue, unit: unit)
    }

    var isDepleted: Bool {
        scaledValue <= 0
    }

    var isLow: Bool {
        switch unit {
        case .cny: return scaledValue > 0 && scaledValue < 10
        case .usd: return scaledValue > 0 && scaledValue < 2
        case .credits, .tokens: return false
        }
    }

    static func format(value: Double, unit: CustomBalanceUnit) -> String {
        guard value.isFinite else { return "—" }
        let absVal = abs(value)
        let sign = value < 0 ? "-" : ""
        switch unit {
        case .cny:
            return "\(sign)¥\(String(format: "%.2f", absVal))"
        case .usd:
            return "\(sign)$\(String(format: "%.2f", absVal))"
        case .credits:
            let formatted: String = {
                if absVal.truncatingRemainder(dividingBy: 1) == 0 && absVal < 1_000_000_000 {
                    let nf = NumberFormatter()
                    nf.numberStyle = .decimal
                    nf.maximumFractionDigits = 0
                    return nf.string(from: NSNumber(value: absVal)) ?? String(format: "%.0f", absVal)
                }
                return String(format: "%.2f", absVal)
            }()
            return "\(sign)\(formatted) Credits"
        case .tokens:
            if absVal == 0 { return "0 tokens" }
            if let compact = DeepSeekTokenFormatter.format(absVal, includePrefix: false) {
                return "\(sign)\(compact) tokens"
            }
            return "\(sign)\(String(format: "%.0f", absVal)) tokens"
        }
    }
}

enum CustomBalanceParser {
    static func parse(
        data: Data,
        providerID: String,
        keyPath: String,
        unit: CustomBalanceUnit,
        divisor: Double,
        at now: Date = Date()
    ) -> Result<CustomBalanceSnapshot, ProviderFetchError> {
        let trimmedPath = keyPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else {
            return .failure(.missingField("(空)"))
        }
        guard divisor.isFinite, divisor > 0 else {
            return .failure(.invalidDivisor)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            return .failure(.invalidResponse)
        }
        guard let extracted = value(atKeyPath: trimmedPath, in: root) else {
            return .failure(.missingField(trimmedPath))
        }
        guard let (rawString, rawValue) = numericValue(extracted) else {
            return .failure(.invalidNumber)
        }
        let scaled = rawValue / divisor
        guard scaled.isFinite else {
            return .failure(.invalidNumber)
        }
        return .success(
            CustomBalanceSnapshot(
                providerID: providerID,
                rawString: rawString,
                rawValue: rawValue,
                scaledValue: scaled,
                unit: unit,
                updated: now
            )
        )
    }

    static func value(atKeyPath keyPath: String, in root: Any) -> Any? {
        let segments = keyPath
            .split(separator: ".")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !segments.isEmpty else { return nil }

        var current: Any = root
        for segment in segments {
            if let dict = current as? [String: Any] {
                guard let next = dict[segment] else { return nil }
                current = next
            } else if let array = current as? [Any], let index = Int(segment),
                      index >= 0, index < array.count {
                current = array[index]
            } else {
                return nil
            }
        }
        return current
    }

    private static func numericValue(_ value: Any) -> (String, Double)? {
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let num = Double(trimmed), num.isFinite else {
                return nil
            }
            return (trimmed, num)
        }
        if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            let d = num.doubleValue
            guard d.isFinite else { return nil }
            return (num.stringValue, d)
        }
        return nil
    }
}

struct ProviderTestResult: Equatable, Sendable {
    let isSuccess: Bool
    let message: String
}

extension QuotaProviderConfig {
    /// Keep the legacy DeepSeek credential exclusively on the official endpoint.
    var keyAccount: String {
        if kind == .deepSeekAPI && !isDeepSeekURLCustomized { return Self.deepSeekID }
        return id + "|" + Data(effectiveEndpointURLString.utf8).base64EncodedString()
    }
}
