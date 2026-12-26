import Foundation

struct BurnTierHysteresis: Sendable, Equatable {
    let holdDuration: TimeInterval
    let downgradeFactor: Double

    private(set) var currentTier: BurnTier
    private var pendingDownshiftSince: Date?

    var hasPendingDownshift: Bool {
        pendingDownshiftSince != nil
    }

    init(
        initialTier: BurnTier = .idle,
        holdDuration: TimeInterval = 5.0,
        downgradeFactor: Double = 0.85
    ) {
        self.currentTier = initialTier
        self.holdDuration = holdDuration
        self.downgradeFactor = downgradeFactor
    }

    mutating func reset(to tier: BurnTier) {
        currentTier = tier
        pendingDownshiftSince = nil
    }

    mutating func update(
        rawTier: BurnTier,
        effectiveRate: Double,
        preset: ThresholdPreset,
        isIdle: Bool,
        isFiveHourOverLimit: Bool = false,
        now: Date
    ) -> BurnTier {
        // Immediate upshift with zero delay.
        if rawTier.rank > currentTier.rank {
            currentTier = rawTier
            pendingDownshiftSince = nil
            return currentTier
        }

        // Same tier cancels any pending downshift.
        if rawTier == currentTier {
            pendingDownshiftSince = nil
            return currentTier
        }

        let downshiftConditionMet: Bool
        if isIdle {
            downshiftConditionMet = true
        } else {
            switch currentTier {
            case .overdrive:
                downshiftConditionMet = !isFiveHourOverLimit && (effectiveRate < preset.boostMaxTokPerMin * downgradeFactor)
            case .boost:
                downshiftConditionMet = effectiveRate < preset.cruiseMaxTokPerMin * downgradeFactor
            case .cruise, .idle:
                downshiftConditionMet = false
            }
        }

        guard downshiftConditionMet else {
            // Stay latched inside the 85%..100% hysteresis deadband.
            pendingDownshiftSince = nil
            return currentTier
        }

        let since = pendingDownshiftSince ?? now
        pendingDownshiftSince = since

        guard now.timeIntervalSince(since) >= holdDuration else {
            return currentTier
        }

        pendingDownshiftSince = nil
        if isIdle {
            currentTier = .idle
        } else if currentTier == .overdrive && rawTier == .cruise && effectiveRate >= preset.cruiseMaxTokPerMin * downgradeFactor {
            currentTier = .boost
        } else {
            currentTier = rawTier
        }
        return currentTier
    }
}

struct BurnAggregator: Sendable {
    let pricingCatalog: PricingCatalog
    let calendar: Calendar

    init(pricingCatalog: PricingCatalog = .defaultCatalog, calendar: Calendar = .current) {
        self.pricingCatalog = pricingCatalog
        self.calendar = calendar
    }

    func aggregate(
        events: [UsageEvent],
        now: Date,
        config: BurnConfig,
        sourceFilter: SourceFilter = .all,
        selectedModelKey: String? = nil,
        malformedLineCount: Int = 0,
        activeFileCount: Int = 0
    ) -> DashboardSnapshot {
        let upperBound = now.addingTimeInterval(5)
        let sevenDaysAgo = now.addingTimeInterval(-7 * 86_400)
        let fiveHoursAgo = now.addingTimeInterval(-5 * 3_600)
        let fiveMinutesAgo = now.addingTimeInterval(-300)
        let oneMinuteAgo = now.addingTimeInterval(-60)
        let startOfToday = calendar.startOfDay(for: now)

        // Source step counts across the 7-day window prior to sourceFilter.
        var appStepCount = 0
        var cliStepCount = 0
        var demoStepCount = 0

        for event in events {
            guard event.timestamp > sevenDaysAgo && event.timestamp <= upperBound else { continue }
            switch event.source {
            case .app: appStepCount += 1
            case .cli: cliStepCount += 1
            case .demo: demoStepCount += 1
            }
        }

        // Apply active source filter.
        let filteredEvents = events.filter { event in
            guard event.timestamp <= upperBound else { return false }
            switch sourceFilter {
            case .all: return true
            case .app: return event.source == .app
            case .cli: return event.source == .cli
            }
        }

        // Prepare 60 contiguous 1-minute sparkline buckets ending at current minute.
        let currentMinuteStart = floorToMinute(now)
        let sparklineStart = currentMinuteStart.addingTimeInterval(-59 * 60)

        struct MutableBucket {
            var totalTokens = 0
            var totalThroughputTokens = 0
            var netUncachedTokens = 0
            var eventCount = 0
            var modelTokens: [String: (name: String, tokens: Int)] = [:]
        }
        var buckets = Array(repeating: MutableBucket(), count: 60)

        // Rolling aggregates.
        var tokens1m = 0
        var tokens5m = 0
        var cost5m = 0.0
        var lastEventAt: Date?
        var fiveHourTokens = 0

        var todayTotalThroughput = 0
        var todayNetUncached = 0
        var todayDisplayTokens = 0
        var todayInputTokens = 0
        var todayCacheReadTokens = 0
        var todayOutputTokens = 0
        var todayEstimatedCost = 0.0
        var todayCacheSavedCost = 0.0
        var usesFallbackPricing = false

        var sevenDayTotalThroughput = 0
        var sevenDayNetUncached = 0
        var sevenDayEstimatedCost = 0.0

        struct MutableModelRow {
            let modelInfo: ModelInfo
            var displayTokens = 0
            var totalThroughput = 0
            var netUncachedTokens = 0
            var inputTokens = 0
            var cacheReadTokens = 0
            var outputTokens = 0
            var estimatedCost = 0.0
            var cacheSavedCost = 0.0
            var stepCount = 0
            var isEstimatedFallback = false
        }
        var modelAccum: [String: MutableModelRow] = [:]

        for event in filteredEvents {
            if event.timestamp <= upperBound {
                if let current = lastEventAt {
                    if event.timestamp > current { lastEventAt = event.timestamp }
                } else {
                    lastEventAt = event.timestamp
                }
            }

            let activeTokens = config.activeTokens(for: event)
            let cost = pricingCatalog.costBreakdown(
                inputTokens: event.inputTokens,
                cacheReadTokens: event.cacheReadTokens,
                outputTokens: event.outputTokens,
                rawModel: event.rawModel
            )
            let info = pricingCatalog.normalize(event.rawModel)

            // 7-day rolling window.
            if event.timestamp > sevenDaysAgo {
                sevenDayTotalThroughput += event.totalThroughput
                sevenDayNetUncached += event.netUncachedTokens
                sevenDayEstimatedCost += cost.estimatedCost
            }

            // Today (calendar start of day).
            if event.timestamp >= startOfToday {
                todayTotalThroughput += event.totalThroughput
                todayNetUncached += event.netUncachedTokens
                todayDisplayTokens += activeTokens
                todayInputTokens += event.inputTokens
                todayCacheReadTokens += event.cacheReadTokens
                todayOutputTokens += event.outputTokens
                todayEstimatedCost += cost.estimatedCost
                todayCacheSavedCost += cost.cacheSavedCost
                if cost.isFallback { usesFallbackPricing = true }

                var row = modelAccum[info.normalizedKey] ?? MutableModelRow(modelInfo: info)
                row.displayTokens += activeTokens
                row.totalThroughput += event.totalThroughput
                row.netUncachedTokens += event.netUncachedTokens
                row.inputTokens += event.inputTokens
                row.cacheReadTokens += event.cacheReadTokens
                row.outputTokens += event.outputTokens
                row.estimatedCost += cost.estimatedCost
                row.cacheSavedCost += cost.cacheSavedCost
                row.stepCount += 1
                row.isEstimatedFallback = row.isEstimatedFallback || cost.isFallback
                modelAccum[info.normalizedKey] = row
            }

            // 5-hour rolling window.
            if event.timestamp > fiveHoursAgo {
                fiveHourTokens += activeTokens
            }

            // 5-minute rolling window.
            if event.timestamp > fiveMinutesAgo {
                tokens5m += activeTokens
                cost5m += cost.estimatedCost
            }

            // 1-minute rolling window.
            if event.timestamp > oneMinuteAgo {
                tokens1m += activeTokens
            }

            // 60-minute sparkline buckets (filtered by selectedModelKey when active).
            let matchesModelFilter = selectedModelKey == nil || selectedModelKey == info.normalizedKey
            if matchesModelFilter {
                let offset = floorToMinute(event.timestamp).timeIntervalSince(sparklineStart)
                let index = Int((offset / 60.0).rounded())
                if index >= 0 && index < 60 {
                    buckets[index].totalTokens += activeTokens
                    buckets[index].totalThroughputTokens += event.totalThroughput
                    buckets[index].netUncachedTokens += event.netUncachedTokens
                    buckets[index].eventCount += 1
                    var entry = buckets[index].modelTokens[info.normalizedKey] ?? (name: info.displayName, tokens: 0)
                    entry.tokens += activeTokens
                    buckets[index].modelTokens[info.normalizedKey] = entry
                }
            }
        }

        let isIdle: Bool
        if let lastEventAt {
            isIdle = now.timeIntervalSince(lastEventAt) > config.idleTimeoutSeconds
        } else {
            isIdle = true
        }

        let burnRate1m = Double(tokens1m)
        let burnRate5m = Double(tokens5m) / 5.0
        let displayBurnRate = isIdle ? 0 : max(burnRate1m, burnRate5m)
        let estimatedCostPerHour = isIdle ? 0 : cost5m * 12.0

        let preset = config.activePreset
        let safeBudget = max(1, preset.fiveHourTokenBudget)
        let fiveHourUsageRatio = Double(fiveHourTokens) / Double(safeBudget)
        let isFiveHourOverLimit = fiveHourUsageRatio >= config.overdriveBudgetRatio

        let tier: BurnTier
        if isIdle {
            tier = .idle
        } else if displayBurnRate > preset.boostMaxTokPerMin || isFiveHourOverLimit {
            tier = .overdrive
        } else if displayBurnRate >= preset.cruiseMaxTokPerMin {
            tier = .boost
        } else {
            tier = .cruise
        }

        let todayPromptTotal = todayInputTokens + todayCacheReadTokens
        let todayCacheHitRate = todayPromptTotal > 0 ? Double(todayCacheReadTokens) / Double(todayPromptTotal) : 0

        let sparkline60m: [SparklineBucket] = buckets.enumerated().map { idx, bucket in
            let minuteStart = sparklineStart.addingTimeInterval(Double(idx) * 60.0)
            let dominant = bucket.modelTokens.max { lhs, rhs in
                if lhs.value.tokens != rhs.value.tokens {
                    return lhs.value.tokens < rhs.value.tokens
                }
                return lhs.key > rhs.key
            }
            return SparklineBucket(
                minuteStart: minuteStart,
                totalTokens: bucket.totalTokens,
                totalThroughputTokens: bucket.totalThroughputTokens,
                netUncachedTokens: bucket.netUncachedTokens,
                dominantModelName: dominant?.value.name,
                dominantModelKey: dominant?.key,
                eventCount: bucket.eventCount
            )
        }

        let breakdownRows: [ModelBreakdownRow] = modelAccum.values
            .map { row in
                let share = todayDisplayTokens > 0 ? Double(row.displayTokens) / Double(todayDisplayTokens) : 0
                return ModelBreakdownRow(
                    modelInfo: row.modelInfo,
                    displayTokens: row.displayTokens,
                    totalThroughput: row.totalThroughput,
                    netUncachedTokens: row.netUncachedTokens,
                    inputTokens: row.inputTokens,
                    cacheReadTokens: row.cacheReadTokens,
                    outputTokens: row.outputTokens,
                    estimatedCost: row.estimatedCost,
                    cacheSavedCost: row.cacheSavedCost,
                    share: share,
                    stepCount: row.stepCount,
                    isEstimatedFallback: row.isEstimatedFallback
                )
            }
            .sorted { lhs, rhs in
                if lhs.displayTokens != rhs.displayTokens {
                    return lhs.displayTokens > rhs.displayTokens
                }
                if lhs.estimatedCost != rhs.estimatedCost {
                    return lhs.estimatedCost > rhs.estimatedCost
                }
                return lhs.modelInfo.displayName < rhs.modelInfo.displayName
            }

        return DashboardSnapshot(
            asOf: now,
            tier: tier,
            burnRate1m: burnRate1m,
            burnRate5m: burnRate5m,
            displayBurnRate: displayBurnRate,
            estimatedCostPerHour: estimatedCostPerHour,
            lastEventAt: lastEventAt,
            isIdle: isIdle,
            isFiveHourOverLimit: isFiveHourOverLimit,
            sparkline60m: sparkline60m,
            fiveHourTokens: fiveHourTokens,
            fiveHourBudget: safeBudget,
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
            todayModelBreakdown: breakdownRows,
            appStepCount: appStepCount,
            cliStepCount: cliStepCount,
            demoStepCount: demoStepCount,
            malformedLineCount: malformedLineCount,
            activeFileCount: activeFileCount,
            usesFallbackPricing: usesFallbackPricing
        )
    }

    private func floorToMinute(_ date: Date) -> Date {
        let interval = date.timeIntervalSince1970
        return Date(timeIntervalSince1970: floor(interval / 60.0) * 60.0)
    }
}
