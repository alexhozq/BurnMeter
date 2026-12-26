import CoreFoundation
import Foundation

struct PricingCatalog: Sendable {
    private(set) var userOverrides: [String: ModelPricing]
    let validationWarnings: [String]

    static let defaultCatalog = PricingCatalog(userOverrides: [:])

    static let fallbackPricing = ModelPricing(
        input: 2.0,
        cacheRead: 0.2,
        output: 10.0,
        isEstimatedFallback: true
    )

    static let builtInModelIDs: [String] = [
        "gemini-4-carbon-high",
        "gemini-helium-medium",
        "gemini-4-hydrogen-xhigh",
        "gemini-4-hydrogen-tiered-high",
        "gemini-4-hydrogen-high",
        "gemini-4-hydrogen-medium",
        "gemini-4-neon-xhigh",
        "gemini-4-neon-high",
        "gemini-4-neon-medium",
        "gemini-pro-orchestrator-neon",
        "gemini-flash-worker-agy",
        "claude-sonnet-5-5-medium",
        "claude-opus-5-5-high",
    ]

    /// Built-in API-equivalent reference pricing (USD per 1M tokens).
    /// Values are reference estimates for comparing relative burn; override via `pricing.json`.
    private static let builtInRates: [(prefix: String, pricing: ModelPricing)] = [
        ("gemini-pro-orchestrator-neon", ModelPricing(input: 3.00, cacheRead: 0.30, output: 15.00)),
        ("gemini-4-carbon", ModelPricing(input: 2.50, cacheRead: 0.25, output: 12.00)),
        ("gemini-4-neon", ModelPricing(input: 1.50, cacheRead: 0.15, output: 8.00)),
        ("gemini-4-hydrogen-tiered", ModelPricing(input: 1.25, cacheRead: 0.125, output: 6.00)),
        ("gemini-4-hydrogen", ModelPricing(input: 1.00, cacheRead: 0.10, output: 5.00)),
        ("gemini-helium", ModelPricing(input: 0.50, cacheRead: 0.05, output: 2.50)),
        ("gemini-flash-worker", ModelPricing(input: 0.30, cacheRead: 0.03, output: 1.50)),
        ("claude-opus-5-5", ModelPricing(input: 5.00, cacheRead: 0.50, output: 25.00)),
        ("claude-sonnet-5-5", ModelPricing(input: 3.00, cacheRead: 0.30, output: 15.00)),
    ]

    private static let explicitModels: [String: (family: String, effort: String?, displayName: String, lightHex: String, darkHex: String)] = [
        "gemini-4-carbon-high": ("Gemini Carbon", "High", "Gemini Carbon · High", "#0F766E", "#2DD4BF"),
        "gemini-helium-medium": ("Gemini Helium", "Medium", "Gemini Helium · Medium", "#2563EB", "#60A5FA"),
        "gemini-4-hydrogen-xhigh": ("Gemini Hydrogen", "XHigh", "Gemini Hydrogen · XHigh", "#0891B2", "#22D3EE"),
        "gemini-4-hydrogen-tiered-high": ("Gemini Hydrogen", "Tiered High", "Gemini Hydrogen · Tiered High", "#0891B2", "#22D3EE"),
        "gemini-4-hydrogen-high": ("Gemini Hydrogen", "High", "Gemini Hydrogen · High", "#0891B2", "#22D3EE"),
        "gemini-4-hydrogen-medium": ("Gemini Hydrogen", "Medium", "Gemini Hydrogen · Medium", "#0891B2", "#22D3EE"),
        "gemini-4-neon-xhigh": ("Gemini Neon", "XHigh", "Gemini Neon · XHigh", "#7C3AED", "#A78BFA"),
        "gemini-4-neon-high": ("Gemini Neon", "High", "Gemini Neon · High", "#7C3AED", "#A78BFA"),
        "gemini-4-neon-medium": ("Gemini Neon", "Medium", "Gemini Neon · Medium", "#7C3AED", "#A78BFA"),
        "gemini-pro-orchestrator-neon": ("Orchestrator", "Neon", "Orchestrator (Neon)", "#4F46E5", "#818CF8"),
        "gemini-flash-worker-agy": ("Gemini Flash", "Worker", "Gemini Flash · Worker", "#0284C7", "#38BDF8"),
        "claude-sonnet-5-5-medium": ("Claude Sonnet 5.5", "Medium", "Claude Sonnet 5.5 · Medium", "#C2410C", "#FB923C"),
        "claude-opus-5-5-high": ("Claude Opus 5.5", "High", "Claude Opus 5.5 · High", "#BE123C", "#FB7185"),
    ]

    private static let familyColors: [String: (light: String, dark: String)] = [
        "gemini carbon": ("#0F766E", "#2DD4BF"),
        "gemini helium": ("#2563EB", "#60A5FA"),
        "gemini hydrogen": ("#0891B2", "#22D3EE"),
        "gemini neon": ("#7C3AED", "#A78BFA"),
        "orchestrator": ("#4F46E5", "#818CF8"),
        "gemini flash": ("#0284C7", "#38BDF8"),
        "claude sonnet": ("#C2410C", "#FB923C"),
        "claude opus": ("#BE123C", "#FB7185"),
    ]

    private static let fallbackPalette: [(light: String, dark: String)] = [
        ("#64748B", "#94A3B8"),
        ("#0F766E", "#2DD4BF"),
        ("#2563EB", "#60A5FA"),
        ("#0891B2", "#22D3EE"),
        ("#7C3AED", "#A78BFA"),
        ("#4F46E5", "#818CF8"),
        ("#C2410C", "#FB923C"),
        ("#BE123C", "#FB7185"),
    ]

    init(userOverrides: [String: ModelPricing] = [:], validationWarnings: [String] = []) {
        var normalized: [String: ModelPricing] = [:]
        var warnings = validationWarnings

        for key in userOverrides.keys.sorted() {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmedKey.isEmpty, let value = userOverrides[key] else {
                warnings.append("忽略空模型键名")
                continue
            }
            guard Self.isValidPricing(value) else {
                warnings.append("已回退默认费率：\(trimmedKey) 含无效或负数单价")
                continue
            }
            normalized[trimmedKey] = ModelPricing(
                input: value.input,
                cacheRead: value.cacheRead,
                output: value.output,
                isEstimatedFallback: false
            )
        }

        self.userOverrides = normalized
        self.validationWarnings = warnings
    }

    static func isValidPricing(_ pricing: ModelPricing) -> Bool {
        pricing.input.isFinite && pricing.input >= 0
            && pricing.cacheRead.isFinite && pricing.cacheRead >= 0
            && pricing.output.isFinite && pricing.output >= 0
    }

    static var defaultOverrideURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("BurnMeter", isDirectory: true)
            .appendingPathComponent("pricing.json", isDirectory: false)
    }

    static func overrideFileModificationDate(at url: URL = defaultOverrideURL) -> Date? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return attrs[.modificationDate] as? Date
    }

    func normalize(_ rawModel: String) -> ModelInfo {
        let trimmed = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed.isEmpty ? "unknown" : trimmed.lowercased()

        if let explicit = Self.explicitModels[key] {
            return ModelInfo(
                rawID: trimmed,
                normalizedKey: key,
                family: explicit.family,
                effort: explicit.effort,
                displayName: explicit.displayName,
                colorHex: explicit.lightHex,
                darkColorHex: explicit.darkHex
            )
        }

        // Pattern: gemini-pro-orchestrator-<tier>
        if key.hasPrefix("gemini-pro-orchestrator-") {
            let tierRaw = String(key.dropFirst("gemini-pro-orchestrator-".count))
            let tier = formatEffort(tierRaw)
            let pair = colorPair(forFamily: "Orchestrator", key: key)
            return ModelInfo(
                rawID: trimmed,
                normalizedKey: key,
                family: "Orchestrator",
                effort: tier,
                displayName: "Orchestrator (\(tier))",
                colorHex: pair.light,
                darkColorHex: pair.dark
            )
        }

        // Pattern: gemini-(4-)?<family>-(tiered-)?<effort>
        if let match = parseGeminiVariant(key) {
            let familyName = "Gemini \(formatToken(match.family))"
            let effortName = match.effort.map { formatEffort($0) }
            let display = effortName.map { "\(familyName) · \($0)" } ?? familyName
            let pair = colorPair(forFamily: familyName, key: key)
            return ModelInfo(
                rawID: trimmed,
                normalizedKey: key,
                family: familyName,
                effort: effortName,
                displayName: display,
                colorHex: pair.light,
                darkColorHex: pair.dark
            )
        }

        // Pattern: claude-<tier>-<maj>-<min>-<effort>
        if let match = parseClaudeVariant(key) {
            let familyName = "Claude \(formatToken(match.tier)) \(match.version)"
            let effortName = match.effort.map { formatEffort($0) }
            let display = effortName.map { "\(familyName) · \($0)" } ?? familyName
            let pair = colorPair(forFamily: familyName, key: key)
            return ModelInfo(
                rawID: trimmed,
                normalizedKey: key,
                family: familyName,
                effort: effortName,
                displayName: display,
                colorHex: pair.light,
                darkColorHex: pair.dark
            )
        }

        // Clean fallback for any unknown model ID.
        let tokens = key.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { formatToken(String($0)) }
        let display = tokens.isEmpty ? "Unknown Model" : tokens.joined(separator: " ")
        let pair = colorPair(forFamily: display, key: key)
        return ModelInfo(
            rawID: trimmed,
            normalizedKey: key,
            family: display,
            effort: nil,
            displayName: display,
            colorHex: pair.light,
            darkColorHex: pair.dark
        )
    }

    func builtInPricing(for rawModel: String) -> ModelPricing {
        let key = rawModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let matched = Self.builtInRates
            .filter({ key.hasPrefix($0.prefix) })
            .max(by: { $0.prefix.count < $1.prefix.count }) {
            return matched.pricing
        }
        return Self.fallbackPricing
    }

    func pricing(for rawModel: String) -> ModelPricing {
        let key = rawModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. User overrides: exact match first, then longest matching prefix.
        if let exact = userOverrides[key] {
            return exact
        }
        if let overridePrefix = userOverrides.keys
            .filter({ !$0.isEmpty && key.hasPrefix($0) })
            .max(by: { $0.count < $1.count }),
           let matched = userOverrides[overridePrefix] {
            return matched
        }

        // 2. Built-in reference table (or flagged fallback).
        return builtInPricing(for: key)
    }

    func costBreakdown(
        inputTokens: Int,
        cacheReadTokens: Int,
        outputTokens: Int,
        rawModel: String
    ) -> (estimatedCost: Double, cacheSavedCost: Double, isFallback: Bool) {
        let rate = pricing(for: rawModel)
        let input = max(0, Double(inputTokens))
        let cache = max(0, Double(cacheReadTokens))
        let output = max(0, Double(outputTokens))

        let estimatedCost = (input * rate.input + cache * rate.cacheRead + output * rate.output) / 1_000_000.0
        let cacheSavedCost = cache * max(0.0, rate.input - rate.cacheRead) / 1_000_000.0
        return (estimatedCost, cacheSavedCost, rate.isEstimatedFallback)
    }

    static func load(overrideURL: URL? = defaultOverrideURL) -> PricingCatalog {
        guard let url = overrideURL,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return .defaultCatalog
        }
        return parseOverrideData(data)
    }

    static func parseOverrideData(_ data: Data) -> PricingCatalog {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            return PricingCatalog(
                userOverrides: [:],
                validationWarnings: ["pricing.json 解析失败，已回退内置默认费率"]
            )
        }

        guard let rootDict = object as? [String: Any] else {
            return PricingCatalog(
                userOverrides: [:],
                validationWarnings: ["pricing.json 根节点需为对象，已回退内置默认费率"]
            )
        }

        let entriesDict: [String: Any]
        if let wrapped = rootDict["models"] as? [String: Any] {
            entriesDict = wrapped
        } else {
            entriesDict = rootDict
        }

        var validOverrides: [String: ModelPricing] = [:]
        var warnings: [String] = []

        for key in entriesDict.keys.sorted() {
            if key.hasPrefix("_") { continue }
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmedKey.isEmpty else {
                warnings.append("忽略空模型键名")
                continue
            }

            guard let entryDict = entriesDict[key] as? [String: Any] else {
                warnings.append("已回退默认费率：\(trimmedKey) 不是有效对象")
                continue
            }

            guard let input = validNonNegativeNumber(entryDict["input"]),
                  let cacheRead = validNonNegativeNumber(entryDict["cacheRead"] ?? entryDict["cache_read"]),
                  let output = validNonNegativeNumber(entryDict["output"]) else {
                warnings.append("已回退默认费率：\(trimmedKey) 缺失字段或包含负数/非法值")
                continue
            }

            validOverrides[trimmedKey] = ModelPricing(
                input: input,
                cacheRead: cacheRead,
                output: output,
                isEstimatedFallback: false
            )
        }

        return PricingCatalog(userOverrides: validOverrides, validationWarnings: warnings)
    }

    enum SaveError: LocalizedError {
        case emptyKey
        case invalidPricing(String)

        var errorDescription: String? {
            switch self {
            case .emptyKey:
                "模型 ID / 前缀不能为空"
            case .invalidPricing(let key):
                "\(key) 包含负数或非法单价"
            }
        }
    }

    static func saveOverrides(
        _ overrides: [String: ModelPricing],
        to url: URL = defaultOverrideURL
    ) throws {
        var sanitizedModels: [String: [String: Double]] = [:]
        for key in overrides.keys.sorted() {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmedKey.isEmpty else {
                throw SaveError.emptyKey
            }
            guard let pricing = overrides[key], isValidPricing(pricing) else {
                throw SaveError.invalidPricing(trimmedKey)
            }
            sanitizedModels[trimmedKey] = [
                "input": pricing.input,
                "cacheRead": pricing.cacheRead,
                "output": pricing.output,
            ]
        }

        let payload: [String: Any] = [
            "_comment": "Optional API-equivalent reference pricing overrides (USD per 1M tokens). Keys match exact model IDs or prefixes.",
            "models": sanitizedModels,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys]
        )

        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func ensureOverrideTemplateExists(at url: URL = defaultOverrideURL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        guard !fm.fileExists(atPath: url.path) else { return }

        var defaults: [String: ModelPricing] = [:]
        for id in builtInModelIDs {
            defaults[id] = defaultCatalog.builtInPricing(for: id)
        }
        try saveOverrides(defaults, to: url)
    }

    // MARK: - Private helpers

    private static func validNonNegativeNumber(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber else { return nil }
        // Reject JSON booleans (`true` / `false`), which bridge to NSNumber.
        if CFGetTypeID(number) == CFBooleanGetTypeID() {
            return nil
        }
        let value = number.doubleValue
        guard value.isFinite && value >= 0 else { return nil }
        return value
    }

    private func parseGeminiVariant(_ key: String) -> (family: String, effort: String?)? {
        let parts = key.split(separator: "-").map(String.init)
        guard parts.count >= 2, parts[0] == "gemini" else { return nil }

        var idx = 1
        // Skip numeric generation tag like "4".
        if idx < parts.count, parts[idx].allSatisfy(\.isNumber) {
            idx += 1
        }
        guard idx < parts.count else { return nil }

        let family = parts[idx]
        idx += 1
        if idx >= parts.count {
            return (family, nil)
        }
        let effort = parts[idx...].joined(separator: "-")
        return (family, effort)
    }

    private func parseClaudeVariant(_ key: String) -> (tier: String, version: String, effort: String?)? {
        let parts = key.split(separator: "-").map(String.init)
        guard parts.count >= 4, parts[0] == "claude" else { return nil }

        let tier = parts[1]
        var idx = 2
        var versionParts: [String] = []
        while idx < parts.count, parts[idx].allSatisfy(\.isNumber) {
            versionParts.append(parts[idx])
            idx += 1
        }
        guard !versionParts.isEmpty else { return nil }
        let version = versionParts.joined(separator: ".")
        let effort = idx < parts.count ? parts[idx...].joined(separator: "-") : nil
        return (tier, version, effort)
    }

    private func formatEffort(_ raw: String) -> String {
        switch raw.lowercased() {
        case "xhigh": return "XHigh"
        case "high": return "High"
        case "medium": return "Medium"
        case "low": return "Low"
        case "minimal": return "Minimal"
        case "tiered-high": return "Tiered High"
        case "tiered-medium": return "Tiered Medium"
        case "tiered-xhigh": return "Tiered XHigh"
        default:
            return raw.split(separator: "-").map { formatToken(String($0)) }.joined(separator: " ")
        }
    }

    private func formatToken(_ raw: String) -> String {
        switch raw.lowercased() {
        case "xhigh": return "XHigh"
        case "agy": return "AGY"
        case "api": return "API"
        case "llm": return "LLM"
        default:
            guard let first = raw.first else { return raw }
            return first.uppercased() + raw.dropFirst()
        }
    }

    private func colorPair(forFamily family: String, key: String) -> (light: String, dark: String) {
        let lower = family.lowercased()
        for (prefix, pair) in Self.familyColors where lower.hasPrefix(prefix) {
            return pair
        }
        var hash: UInt64 = 5381
        for byte in key.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return Self.fallbackPalette[Int(hash % UInt64(Self.fallbackPalette.count))]
    }
}
