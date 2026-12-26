import Foundation

struct DeepSeekTokenRates: Equatable, Sendable {
    let cacheHit: Decimal
    let cacheMiss: Decimal
    let output: Decimal

    /// Blended rate per 1M tokens: 80% input (50% cache hit / 50% miss) + 20% output.
    /// Equivalent to 0.4 * P_hit + 0.4 * P_miss + 0.2 * P_out.
    var blendedPerMillion: Decimal {
        Decimal(string: "0.4")! * cacheHit
            + Decimal(string: "0.4")! * cacheMiss
            + Decimal(string: "0.2")! * output
    }
}

enum DeepSeekEstimatePeriod: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case offPeak = "offPeak"
    case peak = "peak"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "自动（峰谷）"
        case .offPeak: return "空闲"
        case .peak: return "高峰"
        }
    }

    func resolvedIsPeak(at date: Date) -> Bool {
        switch self {
        case .auto: return DeepSeekEstimateModel.isPeak(at: date)
        case .offPeak: return false
        case .peak: return true
        }
    }
}

enum DeepSeekEstimateModel: String, CaseIterable, Identifiable, Sendable {
    case flash = "deepseek-flash"
    case v4Pro = "deepseek-v4-pro"

    var id: String { rawValue }
    var displayName: String { rawValue }

    /// Official Asia/Shanghai Peak schedule: Mon–Fri 09:00–12:00 & 14:00–18:00 (excluding holidays, treated as off-peak).
    static func isPeak(at date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let components = calendar.dateComponents([.weekday, .hour], from: date)
        guard let weekday = components.weekday, let hour = components.hour else { return false }
        // Gregorian weekday: 2 = Monday ... 6 = Friday
        guard (2...6).contains(weekday) else { return false }
        return (9..<12).contains(hour) || (14..<18).contains(hour)
    }

    /// Returns official per-1M rates for supported currencies (CNY, USD), or nil for unknown currencies.
    func officialRates(currency: String, isPeak: Bool) -> DeepSeekTokenRates? {
        let code = currency.uppercased()
        let mult: Decimal = isPeak ? 2 : 1
        switch (self, code) {
        case (.flash, "CNY"):
            return DeepSeekTokenRates(
                cacheHit: Decimal(string: "0.02")! * mult,
                cacheMiss: Decimal(string: "1.00")! * mult,
                output: Decimal(string: "4.00")! * mult
            )
        case (.v4Pro, "CNY"):
            return DeepSeekTokenRates(
                cacheHit: Decimal(string: "0.15")! * mult,
                cacheMiss: Decimal(string: "4.50")! * mult,
                output: Decimal(string: "13.50")! * mult
            )
        case (.flash, "USD"):
            return DeepSeekTokenRates(
                cacheHit: Decimal(string: "0.003")! * mult,
                cacheMiss: Decimal(string: "0.15")! * mult,
                output: Decimal(string: "0.60")! * mult
            )
        case (.v4Pro, "USD"):
            return DeepSeekTokenRates(
                cacheHit: Decimal(string: "0.022")! * mult,
                cacheMiss: Decimal(string: "0.66")! * mult,
                output: Decimal(string: "1.98")! * mult
            )
        default:
            return nil
        }
    }

    func shortCaption(period: DeepSeekEstimatePeriod = .auto, at date: Date = Date()) -> String {
        let periodLabel = period.resolvedIsPeak(at: date) ? "高峰" : "空闲"
        return "\(displayName) · \(periodLabel) · 8:2 / 50% 缓存"
    }

    func assumptionSummary(
        currency: String = "CNY",
        balance: Decimal? = nil,
        secondaryCurrency: String? = nil,
        period: DeepSeekEstimatePeriod = .auto,
        at date: Date = Date()
    ) -> String {
        let code = currency.uppercased()
        let peak = period.resolvedIsPeak(at: date)
        let periodLabel = peak ? "高峰" : "空闲"
        guard let r = officialRates(currency: code, isPeak: peak) else {
            return "无 \(code) 官方单价，暂无法折算可用 Token。"
        }
        let symbol = code == "USD" ? "$" : "¥"
        let blended = Self.formatDecimalRate(r.blendedPerMillion)
        var text = "按 \(displayName)（\(code) \(periodLabel)）官方单价：命中 \(symbol)\(Self.formatDecimalRate(r.cacheHit))/M、未命中 \(symbol)\(Self.formatDecimalRate(r.cacheMiss))/M、输出 \(symbol)\(Self.formatDecimalRate(r.output))/M；80% 输入（50% 缓存）+ 20% 输出综合约 \(symbol)\(blended)/M（法定节假日按空闲计价）"
        if let secondary = secondaryCurrency?.uppercased(), !secondary.isEmpty, secondary != code {
            text += "；另一非零币种（\(secondary)）已按其官方单价一并纳入估算"
        }
        if let balance, balance > 0 {
            let floorTokens = (NSDecimalNumber(decimal: balance).doubleValue / NSDecimalNumber(decimal: r.output).doubleValue) * 1_000_000
            if let floorFormatted = DeepSeekTokenFormatter.format(floorTokens, includePrefix: false) {
                text += "。纯输出保守下界约 \(floorFormatted) tokens"
            }
        }
        return text
    }

    private static func formatDecimalRate(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 4
        formatter.usesGroupingSeparator = false
        return formatter.string(from: number) ?? number.stringValue
    }
}

enum DeepSeekTokenFormatter {
    /// Formatting rules per M7_DEEPSEEK_QUOTA_SPEC.md §4.3:
    /// - 0 -> "0"
    /// - 0 < T < 1,000 -> "<1K"
    /// - 1,000 <= T < 10^6 -> integer "K"
    /// - 10^6 <= T < 10^8 -> 1-decimal "M"
    /// - 10^8 <= T < 10^9 -> integer "M"
    /// - T >= 10^9 -> 2-decimal "B"
    static func format(_ tokens: Double, includePrefix: Bool = true) -> String? {
        guard tokens.isFinite else { return nil }
        if tokens <= 0 { return "0" }
        let prefix = includePrefix ? "~" : ""
        if tokens < 1_000 {
            return "<1K"
        }
        if tokens < 1_000_000 {
            return "\(prefix)\(Int((tokens / 1_000).rounded()))K"
        }
        if tokens < 100_000_000 {
            return String(format: "\(prefix)%.1fM", tokens / 1_000_000)
        }
        if tokens < 1_000_000_000 {
            return String(format: "\(prefix)%.0fM", tokens / 1_000_000)
        }
        return String(format: "\(prefix)%.2fB", tokens / 1_000_000_000)
    }
}

struct DeepSeekCurrencyBalance: Equatable, Sendable {
    let currency: String
    let total: Decimal
    let granted: Decimal
    let toppedUp: Decimal
    let totalRaw: String
    let grantedRaw: String
    let toppedUpRaw: String

    var symbol: String {
        switch currency.uppercased() {
        case "CNY": return "¥"
        case "USD": return "$"
        default: return currency.uppercased() + " "
        }
    }

    var formattedTotal: String { Self.formatMoney(total, symbol: symbol, fallback: totalRaw) }
    var formattedGranted: String { Self.formatMoney(granted, symbol: symbol, fallback: grantedRaw) }
    var formattedToppedUp: String { Self.formatMoney(toppedUp, symbol: symbol, fallback: toppedUpRaw) }

    var isZero: Bool { total == 0 }
    var isNegative: Bool { total < 0 }
    var isDepleted: Bool { total <= 0 }

    var isLow: Bool {
        switch currency.uppercased() {
        case "CNY": return total > 0 && total < 10
        case "USD": return total > 0 && total < 2
        default: return false
        }
    }

    func estimatedTokens(
        for model: DeepSeekEstimateModel,
        period: DeepSeekEstimatePeriod = .auto,
        at date: Date
    ) -> Double? {
        guard let rates = model.officialRates(currency: currency, isPeak: period.resolvedIsPeak(at: date)) else {
            return nil
        }
        if total <= 0 { return 0 }
        let amount = NSDecimalNumber(decimal: total).doubleValue
        let blended = NSDecimalNumber(decimal: rates.blendedPerMillion).doubleValue
        guard amount.isFinite, blended.isFinite, blended > 0 else { return nil }
        return (amount / blended) * 1_000_000
    }

    func outputFloorTokens(
        for model: DeepSeekEstimateModel,
        period: DeepSeekEstimatePeriod = .auto,
        at date: Date
    ) -> Double? {
        guard let rates = model.officialRates(currency: currency, isPeak: period.resolvedIsPeak(at: date)) else {
            return nil
        }
        if total <= 0 { return 0 }
        let amount = NSDecimalNumber(decimal: total).doubleValue
        let outRate = NSDecimalNumber(decimal: rates.output).doubleValue
        guard amount.isFinite, outRate.isFinite, outRate > 0 else { return nil }
        return (amount / outRate) * 1_000_000
    }

    func formattedEstimatedTokens(
        for model: DeepSeekEstimateModel,
        period: DeepSeekEstimatePeriod = .auto,
        at date: Date
    ) -> String? {
        guard let tokens = estimatedTokens(for: model, period: period, at: date) else { return nil }
        guard let formatted = DeepSeekTokenFormatter.format(tokens, includePrefix: tokens > 0) else { return nil }
        return "\(formatted) tokens"
    }

    private static func formatMoney(_ value: Decimal, symbol: String, fallback: String) -> String {
        let d = NSDecimalNumber(decimal: value).doubleValue
        guard d.isFinite else { return "\(symbol)\(fallback)" }
        if value < 0 {
            return "-\(symbol)\(String(format: "%.2f", abs(d)))"
        }
        return "\(symbol)\(String(format: "%.2f", d))"
    }
}

struct DeepSeekBalanceSnapshot: Equatable, Sendable {
    let isAvailable: Bool
    let balances: [DeepSeekCurrencyBalance]
    let updated: Date

    /// Balances to display per M7_DEEPSEEK_QUOTA_SPEC.md §5.1:
    /// - If one or more currencies have balance > 0, display only those non-zero currencies (CNY first, then USD, then others).
    /// - Never merge CNY and USD with a fixed FX rate.
    /// - If all currencies are <= 0, display the preferred currency (CNY, else first).
    var displayBalances: [DeepSeekCurrencyBalance] {
        let positive = balances.filter { $0.total > 0 }
        if !positive.isEmpty {
            return positive.sorted { lhs, rhs in
                Self.currencySortRank(lhs.currency) < Self.currencySortRank(rhs.currency)
            }
        }
        if let cny = balances.first(where: { $0.currency.uppercased() == "CNY" }) {
            return [cny]
        }
        if let first = balances.first {
            return [first]
        }
        return []
    }

    var primaryBalance: DeepSeekCurrencyBalance? {
        displayBalances.first
    }

    var hasMultipleDisplayCurrencies: Bool {
        displayBalances.count > 1
    }

    private static func currencySortRank(_ code: String) -> Int {
        switch code.uppercased() {
        case "CNY": return 0
        case "USD": return 1
        default: return 2
        }
    }
}

enum DeepSeekKeySource: Equatable, Sendable {
    case keychain
    case environment
    case none

    var statusText: String {
        switch self {
        case .keychain: return "已保存至钥匙串"
        case .environment: return "使用环境变量 DEEPSEEK_API_KEY"
        case .none: return "未配置"
        }
    }
}

enum DeepSeekBalanceParser {
    static func parse(_ data: Data, at now: Date = Date()) -> DeepSeekBalanceSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let isAvailable = root["is_available"] as? Bool,
              let infos = root["balance_infos"] as? [[String: Any]] else {
            return nil
        }

        var parsed: [DeepSeekCurrencyBalance] = []
        for item in infos {
            guard let currency = item["currency"] as? String, !currency.isEmpty,
                  let totalRaw = stringNumber(item["total_balance"]),
                  let total = Decimal(string: totalRaw) else {
                continue
            }
            let grantedRaw = stringNumber(item["granted_balance"]) ?? "0.00"
            let toppedUpRaw = stringNumber(item["topped_up_balance"]) ?? "0.00"
            parsed.append(
                DeepSeekCurrencyBalance(
                    currency: currency.uppercased(),
                    total: total,
                    granted: Decimal(string: grantedRaw) ?? 0,
                    toppedUp: Decimal(string: toppedUpRaw) ?? 0,
                    totalRaw: totalRaw,
                    grantedRaw: grantedRaw,
                    toppedUpRaw: toppedUpRaw
                )
            )
        }
        guard !parsed.isEmpty else { return nil }
        return DeepSeekBalanceSnapshot(isAvailable: isAvailable, balances: parsed, updated: now)
    }

    private static func stringNumber(_ value: Any?) -> String? {
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            return num.stringValue
        }
        return nil
    }
}
