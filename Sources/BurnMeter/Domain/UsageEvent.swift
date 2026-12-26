import Foundation

enum SourceKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case app
    case cli
    case demo

    var id: String { rawValue }

    var label: String {
        switch self {
        case .app: "App"
        case .cli: "CLI"
        case .demo: "Demo"
        }
    }
}

enum SourceFilter: String, Sendable, CaseIterable, Identifiable {
    case all
    case app
    case cli

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "All"
        case .app: "App"
        case .cli: "CLI"
        }
    }
}

enum MetricMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case net
    case total

    var id: String { rawValue }

    var label: String {
        switch self {
        case .net: "净新增 (Net)"
        case .total: "总吞吐 (Total)"
        }
    }

    var shortLabel: String {
        switch self {
        case .net: "净新增"
        case .total: "总吞吐"
        }
    }
}

struct ThresholdPreset: Codable, Equatable, Sendable {
    var cruiseMaxTokPerMin: Double
    var boostMaxTokPerMin: Double
    var fiveHourTokenBudget: Int
    var heavyTurnTokens: Int

    static let defaultNet = ThresholdPreset(
        cruiseMaxTokPerMin: 15_000,
        boostMaxTokPerMin: 60_000,
        fiveHourTokenBudget: 5_000_000,
        heavyTurnTokens: 25_000
    )

    static let defaultTotal = ThresholdPreset(
        cruiseMaxTokPerMin: 150_000,
        boostMaxTokPerMin: 450_000,
        fiveHourTokenBudget: 35_000_000,
        heavyTurnTokens: 250_000
    )

    static func defaultPreset(for mode: MetricMode) -> ThresholdPreset {
        switch mode {
        case .net: .defaultNet
        case .total: .defaultTotal
        }
    }

    static func quickBudgetChips(for mode: MetricMode) -> [Int] {
        switch mode {
        case .net: [2_000_000, 5_000_000, 10_000_000]
        case .total: [15_000_000, 35_000_000, 50_000_000]
        }
    }
}

enum BurnTier: String, Codable, Sendable, CaseIterable, Identifiable {
    case idle
    case cruise
    case boost
    case overdrive

    var id: String { rawValue }

    var rank: Int {
        switch self {
        case .idle: 0
        case .cruise: 1
        case .boost: 2
        case .overdrive: 3
        }
    }

    /// Adaptive animation frame rate. Zero means timer is completely stopped.
    var targetFPS: Double {
        switch self {
        case .idle: 0
        case .cruise: 2
        case .boost: 6
        case .overdrive: 10
        }
    }

    var statusLabel: String {
        switch self {
        case .idle: "熄火待机"
        case .cruise: "巡航中"
        case .boost: "加速燃烧"
        case .overdrive: "过载预警"
        }
    }
}

enum MenuBarDisplayMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case minimal
    case compact
    case geek

    var id: String { rawValue }

    var label: String {
        switch self {
        case .minimal: "Minimal"
        case .compact: "Compact"
        case .geek: "Geek"
        }
    }

    var localizedLabel: String {
        switch self {
        case .minimal: "极简"
        case .compact: "精简"
        case .geek: "极客"
        }
    }
}

enum DemoBoostMode: String, Sendable, CaseIterable, Identifiable {
    case off
    case idle
    case cruise
    case boost
    case overdrive

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .idle: "Idle"
        case .cruise: "Cruise"
        case .boost: "Boost"
        case .overdrive: "Overdrive"
        }
    }

    var shortLabel: String {
        switch self {
        case .off: "关"
        case .idle: "Idle"
        case .cruise: "Cruise"
        case .boost: "Boost"
        case .overdrive: "Overdrive"
        }
    }

    var menuLabel: String {
        switch self {
        case .off: "关 (真实日志)"
        case .idle: "Idle 熄火"
        case .cruise: "Cruise 巡航"
        case .boost: "Boost 加速"
        case .overdrive: "Overdrive 过载"
        }
    }
}

struct ModelInfo: Sendable, Hashable, Codable {
    let rawID: String
    let normalizedKey: String
    let family: String
    let effort: String?
    let displayName: String
    let colorHex: String
    let darkColorHex: String

    init(
        rawID: String,
        normalizedKey: String,
        family: String,
        effort: String?,
        displayName: String,
        colorHex: String,
        darkColorHex: String? = nil
    ) {
        self.rawID = rawID
        self.normalizedKey = normalizedKey
        self.family = family
        self.effort = effort
        self.displayName = displayName
        self.colorHex = colorHex
        self.darkColorHex = darkColorHex ?? colorHex
    }
}

struct ModelPricing: Sendable, Codable, Equatable {
    /// USD per 1M uncached input tokens.
    let input: Double
    /// USD per 1M cache-read input tokens.
    let cacheRead: Double
    /// USD per 1M output tokens.
    let output: Double
    /// True when no built-in or user-override rate matched and fallback pricing was used.
    let isEstimatedFallback: Bool

    init(input: Double, cacheRead: Double, output: Double, isEstimatedFallback: Bool = false) {
        self.input = input
        self.cacheRead = cacheRead
        self.output = output
        self.isEstimatedFallback = isEstimatedFallback
    }
}

struct UsageEvent: Sendable, Equatable, Identifiable {
    let id: String
    let timestamp: Date
    let source: SourceKind
    let conversationID: String
    let stepIndex: Int
    let rawModel: String
    /// Uncached new input tokens (excludes `cacheReadTokens`).
    let inputTokens: Int
    /// Prompt tokens reused from cache.
    let cacheReadTokens: Int
    let outputTokens: Int
    let status: String

    var totalThroughput: Int {
        inputTokens + cacheReadTokens + outputTokens
    }

    var netUncachedTokens: Int {
        inputTokens + outputTokens
    }

    var promptTotal: Int {
        inputTokens + cacheReadTokens
    }

    var cacheHitRate: Double {
        guard promptTotal > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(promptTotal)
    }
}

struct BurnConfig: Sendable, Equatable, Codable {
    var displayMode: MenuBarDisplayMode = .compact
    var metricMode: MetricMode = .net
    var netPreset: ThresholdPreset = .defaultNet
    var totalPreset: ThresholdPreset = .defaultTotal
    var overdriveBudgetRatio: Double = 0.85
    var idleTimeoutSeconds: TimeInterval = 120
    var watchAppLogs: Bool = true
    var watchCLILogs: Bool = true
    var overloadNotificationsEnabled: Bool = true
    var overloadNotifyOnRate: Bool = false
    var overloadNotifyCooldownSeconds: TimeInterval = 1_800

    var activePreset: ThresholdPreset {
        get {
            switch metricMode {
            case .net: netPreset
            case .total: totalPreset
            }
        }
        set {
            switch metricMode {
            case .net: netPreset = newValue
            case .total: totalPreset = newValue
            }
        }
    }

    /// Convenience proxy bound to `metricMode` (kept separate from stored presets).
    var countTotalThroughput: Bool {
        get { metricMode == .total }
        set { metricMode = newValue ? .total : .net }
    }

    var fiveHourTokenBudget: Int {
        get { activePreset.fiveHourTokenBudget }
        set { activePreset.fiveHourTokenBudget = newValue }
    }

    var cruiseMaxTokPerMin: Double {
        get { activePreset.cruiseMaxTokPerMin }
        set { activePreset.cruiseMaxTokPerMin = newValue }
    }

    var boostMaxTokPerMin: Double {
        get { activePreset.boostMaxTokPerMin }
        set { activePreset.boostMaxTokPerMin = newValue }
    }

    var heavyTurnTokens: Int {
        get { activePreset.heavyTurnTokens }
        set { activePreset.heavyTurnTokens = newValue }
    }

    func activeTokens(for event: UsageEvent) -> Int {
        switch metricMode {
        case .net: event.netUncachedTokens
        case .total: event.totalThroughput
        }
    }
}

struct SparklineBucket: Sendable, Equatable, Identifiable {
    let minuteStart: Date
    let totalTokens: Int
    let totalThroughputTokens: Int
    let netUncachedTokens: Int
    let dominantModelName: String?
    let dominantModelKey: String?
    let eventCount: Int

    var id: Date { minuteStart }
}

struct ModelBreakdownRow: Sendable, Equatable, Identifiable {
    let modelInfo: ModelInfo
    let displayTokens: Int
    let totalThroughput: Int
    let netUncachedTokens: Int
    let inputTokens: Int
    let cacheReadTokens: Int
    let outputTokens: Int
    let estimatedCost: Double
    let cacheSavedCost: Double
    let share: Double
    let stepCount: Int
    let isEstimatedFallback: Bool

    var id: String { modelInfo.normalizedKey }
}

struct TurnBurst: Sendable, Equatable, Identifiable {
    let id: UUID
    let tokens: Int
    let modelName: String
    let createdAt: Date
    let isHeavyTurn: Bool

    init(
        id: UUID = UUID(),
        tokens: Int,
        modelName: String,
        createdAt: Date = Date(),
        isHeavyTurn: Bool = false
    ) {
        self.id = id
        self.tokens = tokens
        self.modelName = modelName
        self.createdAt = createdAt
        self.isHeavyTurn = isHeavyTurn
    }
}

struct DashboardSnapshot: Sendable, Equatable {
    let asOf: Date
    let tier: BurnTier
    let burnRate1m: Double
    let burnRate5m: Double
    let displayBurnRate: Double
    let estimatedCostPerHour: Double
    let lastEventAt: Date?
    let isIdle: Bool
    let isFiveHourOverLimit: Bool
    let sparkline60m: [SparklineBucket]
    let fiveHourTokens: Int
    let fiveHourBudget: Int
    let fiveHourUsageRatio: Double
    let todayTotalThroughput: Int
    let todayNetUncached: Int
    let todayDisplayTokens: Int
    let todayInputTokens: Int
    let todayCacheReadTokens: Int
    let todayOutputTokens: Int
    let todayCacheHitRate: Double
    let todayEstimatedCost: Double
    let todayCacheSavedCost: Double
    let sevenDayTotalThroughput: Int
    let sevenDayNetUncached: Int
    let sevenDayEstimatedCost: Double
    let todayModelBreakdown: [ModelBreakdownRow]
    let appStepCount: Int
    let cliStepCount: Int
    let demoStepCount: Int
    let malformedLineCount: Int
    let activeFileCount: Int
    let usesFallbackPricing: Bool

    func withTier(_ effectiveTier: BurnTier) -> DashboardSnapshot {
        guard effectiveTier != tier else { return self }
        return DashboardSnapshot(
            asOf: asOf,
            tier: effectiveTier,
            burnRate1m: burnRate1m,
            burnRate5m: burnRate5m,
            displayBurnRate: displayBurnRate,
            estimatedCostPerHour: estimatedCostPerHour,
            lastEventAt: lastEventAt,
            isIdle: isIdle,
            isFiveHourOverLimit: isFiveHourOverLimit,
            sparkline60m: sparkline60m,
            fiveHourTokens: fiveHourTokens,
            fiveHourBudget: fiveHourBudget,
            fiveHourUsageRatio: fiveHourUsageRatio,
            todayTotalThroughput: todayTotalThroughput,
            todayNetUncached: todayNetUncached,
            todayDisplayTokens: todayDisplayTokens,
            todayInputTokens: todayInputTokens,
            todayCacheReadTokens: todayCacheReadTokens,
            todayOutputTokens: todayOutputTokens,
            todayCacheHitRate: todayCacheHitRate,
            todayEstimatedCost: todayEstimatedCost,
            todayCacheSavedCost: todayCacheSavedCost,
            sevenDayTotalThroughput: sevenDayTotalThroughput,
            sevenDayNetUncached: sevenDayNetUncached,
            sevenDayEstimatedCost: sevenDayEstimatedCost,
            todayModelBreakdown: todayModelBreakdown,
            appStepCount: appStepCount,
            cliStepCount: cliStepCount,
            demoStepCount: demoStepCount,
            malformedLineCount: malformedLineCount,
            activeFileCount: activeFileCount,
            usesFallbackPricing: usesFallbackPricing
        )
    }

    static func empty(now: Date = Date(), config: BurnConfig = BurnConfig(), calendar: Calendar = .current) -> DashboardSnapshot {
        let aggregator = BurnAggregator(pricingCatalog: .defaultCatalog, calendar: calendar)
        return aggregator.aggregate(events: [], now: now, config: config)
    }
}

enum TokenFormatter {
    static func compactCount(_ value: Int) -> String {
        compactCount(Double(value))
    }

    static func compactCount(_ value: Double) -> String {
        let absVal = abs(value)
        let sign = value < 0 ? "-" : ""
        if absVal >= 1_000_000 {
            let scaled = absVal / 1_000_000
            return "\(sign)\(String(format: "%.1f", scaled))M"
        } else if absVal >= 1_000 {
            let scaled = absVal / 1_000
            return scaled >= 100 ? "\(sign)\(String(format: "%.0f", scaled))k" : "\(sign)\(String(format: "%.1f", scaled))k"
        } else {
            return "\(sign)\(String(format: "%.0f", absVal))"
        }
    }

    static func compactChip(_ value: Int) -> String {
        if value >= 1_000_000 {
            let scaled = Double(value) / 1_000_000.0
            let formatted = String(format: "%.1f", scaled)
            return formatted.hasSuffix(".0") ? "\(Int(scaled.rounded()))M" : "\(formatted)M"
        }
        if value >= 1_000 {
            let scaled = Double(value) / 1_000.0
            let formatted = String(format: "%.1f", scaled)
            return formatted.hasSuffix(".0") ? "\(Int(scaled.rounded()))k" : "\(formatted)k"
        }
        return "\(value)"
    }

    static func compactRate(_ tokPerMin: Double) -> String {
        "\(compactCount(tokPerMin))/m"
    }

    static func exactCount(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func currency(_ value: Double) -> String {
        let absVal = abs(value)
        let sign = value < 0 ? "-" : ""
        if absVal > 0 && absVal < 0.01 {
            return "\(sign)$\(String(format: "%.3f", absVal))"
        }
        return "\(sign)$\(String(format: "%.2f", absVal))"
    }

    static func percent(_ ratio: Double) -> String {
        "\(Int((ratio * 100).rounded()))%"
    }
}
