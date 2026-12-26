import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import BurnMeter

@Suite("BurnAggregator & FlameEngine Tests")
struct BurnAggregatorTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeEvent(
        id: String = UUID().uuidString,
        timestamp: Date,
        source: SourceKind = .app,
        model: String = "gemini-4-neon-xhigh",
        input: Int,
        cache: Int,
        output: Int,
        step: Int = 1
    ) -> UsageEvent {
        UsageEvent(
            id: id,
            timestamp: timestamp,
            source: source,
            conversationID: "conv-1",
            stepIndex: step,
            rawModel: model,
            inputTokens: input,
            cacheReadTokens: cache,
            outputTokens: output,
            status: "DONE"
        )
    }

    @Test("Aggregates windows, sparkline dominant model, cache hit rate, and accounting toggle")
    func aggregatesWindowsAndAccounting() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let catalog = PricingCatalog(userOverrides: [
            "gemini-4-neon-xhigh": ModelPricing(input: 2.0, cacheRead: 0.2, output: 10.0),
            "gemini-4-carbon-high": ModelPricing(input: 4.0, cacheRead: 0.4, output: 20.0),
        ])
        let aggregator = BurnAggregator(pricingCatalog: catalog, calendar: utcCalendar)
        var config = BurnConfig()
        config.metricMode = .total
        config.fiveHourTokenBudget = 100_000

        let events = [
            // 20s ago (inside 1m, 5m, 60m, 5h, today, 7d)
            makeEvent(timestamp: now.addingTimeInterval(-20), source: .app, model: "gemini-4-neon-xhigh", input: 1_000, cache: 3_000, output: 500, step: 1),
            // 2m ago (inside 5m, 60m, 5h, today, 7d)
            makeEvent(timestamp: now.addingTimeInterval(-120), source: .cli, model: "gemini-4-carbon-high", input: 2_000, cache: 6_000, output: 1_000, step: 2),
            // 3h ago (inside 5h, today, 7d)
            makeEvent(timestamp: now.addingTimeInterval(-3 * 3600), source: .app, model: "gemini-4-carbon-high", input: 5_000, cache: 15_000, output: 2_000, step: 3),
            // 3d ago (only 7d)
            makeEvent(timestamp: now.addingTimeInterval(-3 * 86_400), source: .cli, model: "gemini-4-neon-xhigh", input: 10_000, cache: 0, output: 1_000, step: 4),
        ]

        let totalSnap = aggregator.aggregate(events: events, now: now, config: config)
        #expect(totalSnap.isIdle == false)
        #expect(totalSnap.burnRate1m == 4_500)
        #expect(totalSnap.burnRate5m == Double(4_500 + 9_000) / 5.0)
        #expect(totalSnap.displayBurnRate == 4_500)
        #expect(totalSnap.tier == .cruise)
        #expect(totalSnap.fiveHourTokens == 4_500 + 9_000 + 22_000)
        #expect(abs(totalSnap.fiveHourUsageRatio - 0.355) < 1e-9)
        #expect(totalSnap.todayTotalThroughput == 35_500)
        #expect(totalSnap.todayNetUncached == 1_500 + 3_000 + 7_000)
        #expect(abs(totalSnap.todayCacheHitRate - 0.75) < 1e-9)
        #expect(totalSnap.sevenDayTotalThroughput == 35_500 + 11_000)
        #expect(totalSnap.appStepCount == 2)
        #expect(totalSnap.cliStepCount == 2)
        #expect(totalSnap.sparkline60m.count == 60)

        let neonBucket = totalSnap.sparkline60m.first { $0.dominantModelKey == "gemini-4-neon-xhigh" }
        #expect(neonBucket?.totalTokens == 4_500)

        // Toggle net uncached mode (independent preset loads).
        config.metricMode = .net
        let netSnap = aggregator.aggregate(events: events, now: now, config: config)
        #expect(netSnap.burnRate1m == 1_500)
        #expect(netSnap.todayDisplayTokens == 11_500)
        #expect(netSnap.fiveHourTokens == 11_500)
        #expect(netSnap.fiveHourBudget == 5_000_000)
    }

    @Test("Uses effectiveRate = max(rate1m, rate5m) to prevent cliff drops")
    func effectiveRateMaxPreventsCliff() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let aggregator = BurnAggregator(calendar: utcCalendar)
        let config = BurnConfig() // Default Net: cruiseMax = 15k, boostMax = 60k

        // Heavy burst 3m ago (100k net => 5m avg = 20k/m), tiny 500 tok turn 10s ago (1m rate = 500/m).
        let events = [
            makeEvent(timestamp: now.addingTimeInterval(-180), input: 80_000, cache: 0, output: 20_000),
            makeEvent(timestamp: now.addingTimeInterval(-10), input: 400, cache: 0, output: 100),
        ]

        let snap = aggregator.aggregate(events: events, now: now, config: config)
        #expect(snap.burnRate1m == 500)
        #expect(abs(snap.burnRate5m - 20_100) < 1e-6)
        #expect(snap.displayBurnRate == snap.burnRate5m)
        #expect(snap.tier == .boost)
    }

    @Test("Persists independent Net and Total presets without cross-contamination")
    func independentDualPresets() {
        var config = BurnConfig()
        #expect(config.metricMode == .net)
        #expect(config.activePreset == .defaultNet)
        #expect(config.cruiseMaxTokPerMin == 15_000)
        #expect(config.boostMaxTokPerMin == 60_000)
        #expect(config.fiveHourTokenBudget == 5_000_000)
        #expect(config.heavyTurnTokens == 25_000)

        config.fiveHourTokenBudget = 8_000_000
        config.metricMode = .total
        #expect(config.activePreset == .defaultTotal)
        #expect(config.cruiseMaxTokPerMin == 150_000)
        #expect(config.boostMaxTokPerMin == 450_000)
        #expect(config.fiveHourTokenBudget == 35_000_000)
        #expect(config.heavyTurnTokens == 250_000)

        config.fiveHourTokenBudget = 50_000_000
        config.metricMode = .net
        #expect(config.fiveHourTokenBudget == 8_000_000)
        config.metricMode = .total
        #expect(config.fiveHourTokenBudget == 50_000_000)
    }

    @Test("Computes all 4 BurnTier transitions including exact 85% boundary and idle power-save")
    func tierTransitions() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let aggregator = BurnAggregator(calendar: utcCalendar)
        var config = BurnConfig()
        config.fiveHourTokenBudget = 100_000
        config.cruiseMaxTokPerMin = 8_000
        config.boostMaxTokPerMin = 30_000
        config.overdriveBudgetRatio = 0.85
        config.idleTimeoutSeconds = 120

        // 1. Idle (last event > 120s ago even if 5h budget exceeded -> idle + isFiveHourOverLimit = true).
        let idleEvents = [makeEvent(timestamp: now.addingTimeInterval(-180), input: 95_000, cache: 0, output: 0)]
        let idleSnap = aggregator.aggregate(events: idleEvents, now: now, config: config)
        #expect(idleSnap.isIdle == true)
        #expect(idleSnap.isFiveHourOverLimit == true)
        #expect(idleSnap.tier == .idle)
        #expect(idleSnap.displayBurnRate == 0)

        // 2. Cruise (< 8k tok/min).
        let cruiseEvents = [makeEvent(timestamp: now.addingTimeInterval(-10), input: 4_000, cache: 0, output: 0)]
        #expect(aggregator.aggregate(events: cruiseEvents, now: now, config: config).tier == .cruise)

        // 3. Boost (8k - 30k tok/min).
        let boostEvents = [makeEvent(timestamp: now.addingTimeInterval(-10), input: 18_000, cache: 0, output: 0)]
        #expect(aggregator.aggregate(events: boostEvents, now: now, config: config).tier == .boost)

        // 4. Overdrive via rate (> 30k tok/min).
        let fastEvents = [makeEvent(timestamp: now.addingTimeInterval(-10), input: 35_000, cache: 0, output: 0)]
        #expect(aggregator.aggregate(events: fastEvents, now: now, config: config).tier == .overdrive)

        // 5. Overdrive via exact 85.0% boundary (`>= 0.85`).
        let exactBoundaryEvents = [
            makeEvent(timestamp: now.addingTimeInterval(-10), input: 2_000, cache: 0, output: 0),
            makeEvent(timestamp: now.addingTimeInterval(-3600), input: 83_000, cache: 0, output: 0),
        ]
        let exactSnap = aggregator.aggregate(events: exactBoundaryEvents, now: now, config: config)
        #expect(abs(exactSnap.fiveHourUsageRatio - 0.85) < 1e-9)
        #expect(exactSnap.isFiveHourOverLimit == true)
        #expect(exactSnap.tier == .overdrive)
    }

    @Test("BurnTierHysteresis enforces instant upshift, 85% deadband, 5s downshift, idle debounce, and reset bypass")
    func tierHysteresisBehavior() {
        let preset = ThresholdPreset.defaultNet // cruiseMax 15k, boostMax 60k
        var h = BurnTierHysteresis(initialTier: .cruise, holdDuration: 5.0, downgradeFactor: 0.85)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Instant upshift to overdrive.
        #expect(h.update(rawTier: .overdrive, effectiveRate: 70_000, preset: preset, isIdle: false, now: t0) == .overdrive)

        // Deadband (55k >= 60k * 0.85 = 51k) -> holds overdrive even after 10s.
        #expect(h.update(rawTier: .boost, effectiveRate: 55_000, preset: preset, isIdle: false, now: t0.addingTimeInterval(1)) == .overdrive)
        #expect(h.hasPendingDownshift == false)
        #expect(h.update(rawTier: .boost, effectiveRate: 55_000, preset: preset, isIdle: false, now: t0.addingTimeInterval(11)) == .overdrive)

        // Drop below 51k (e.g. 40k): starts 5s timer.
        #expect(h.update(rawTier: .boost, effectiveRate: 40_000, preset: preset, isIdle: false, now: t0.addingTimeInterval(12)) == .overdrive)
        #expect(h.hasPendingDownshift == true)
        #expect(h.update(rawTier: .boost, effectiveRate: 40_000, preset: preset, isIdle: false, now: t0.addingTimeInterval(16.9)) == .overdrive)
        #expect(h.update(rawTier: .boost, effectiveRate: 40_000, preset: preset, isIdle: false, now: t0.addingTimeInterval(17.1)) == .boost)

        // Idle debounce: holds boost for 5s before dropping to idle.
        #expect(h.update(rawTier: .idle, effectiveRate: 0, preset: preset, isIdle: true, now: t0.addingTimeInterval(20)) == .boost)
        #expect(h.update(rawTier: .idle, effectiveRate: 0, preset: preset, isIdle: true, now: t0.addingTimeInterval(25.1)) == .idle)

        // Demo bypass reset drops or jumps immediately.
        h.reset(to: .overdrive)
        #expect(h.currentTier == .overdrive)
        h.reset(to: .idle)
        #expect(h.currentTier == .idle)
        #expect(h.hasPendingDownshift == false)
    }

    @Test("Filters by source and filters sparkline by model without hiding breakdown rows")
    func sourceAndModelFiltering() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let aggregator = BurnAggregator(calendar: utcCalendar)
        let config = BurnConfig()

        let events = [
            makeEvent(timestamp: now.addingTimeInterval(-20), source: .app, model: "gemini-4-neon-xhigh", input: 3_000, cache: 0, output: 0),
            makeEvent(timestamp: now.addingTimeInterval(-25), source: .cli, model: "claude-opus-5-5-high", input: 5_000, cache: 0, output: 0),
        ]

        let appOnly = aggregator.aggregate(events: events, now: now, config: config, sourceFilter: .app)
        #expect(appOnly.todayTotalThroughput == 3_000)
        #expect(appOnly.appStepCount == 1)
        #expect(appOnly.cliStepCount == 1)

        let modelFiltered = aggregator.aggregate(
            events: events,
            now: now,
            config: config,
            sourceFilter: .all,
            selectedModelKey: "gemini-4-neon-xhigh"
        )
        #expect(modelFiltered.todayModelBreakdown.count == 2)
        let sparkSum = modelFiltered.sparkline60m.reduce(0) { $0 + $1.totalTokens }
        #expect(sparkSum == 3_000)
    }

    @Test("TokenFormatter formats million-scale values with 1 decimal place")
    func tokenFormatterMillionPrecision() {
        #expect(TokenFormatter.compactCount(1_200_000) == "1.2M")
        #expect(TokenFormatter.compactCount(20_200_000) == "20.2M")
        #expect(TokenFormatter.compactCount(120_000) == "120k")
        #expect(TokenFormatter.compactCount(18_400) == "18.4k")
        #expect(TokenFormatter.compactChip(5_000_000) == "5M")
        #expect(TokenFormatter.compactChip(35_000_000) == "35M")
    }

    @Test("FlameIconRenderer pre-bakes 51 frames with non-template Idle+5h>=85% and 0 fps power protections")
    @MainActor
    func flameRendererAndAnimatorBehavior() {
        let renderer = FlameIconRenderer()
        #expect(renderer.prebakedStandardFrameCount == 51)
        #expect(renderer.frameCount(for: .idle) == 1)
        #expect(renderer.frameCount(for: .cruise) == 4)
        #expect(renderer.frameCount(for: .boost) == 12)
        #expect(renderer.frameCount(for: .overdrive) == 8)

        let idleFrame = renderer.frame(for: .idle, isFiveHourOverLimit: false, index: 0)
        #expect(idleFrame.isTemplate == true)
        #expect(idleFrame.size == NSSize(width: 18, height: 18))

        let idleOverLimitFrame = renderer.frame(for: .idle, isFiveHourOverLimit: true, index: 0)
        #expect(idleOverLimitFrame.isTemplate == false)
        #expect(idleOverLimitFrame.size == NSSize(width: 18, height: 18))

        // Verify red dot exists and Light vs Dark baked CGImages differ.
        let lightOverCG = renderer.bakedCGImage(for: .idle, isFiveHourOverLimit: true, index: 0, isDark: false)
        let darkOverCG = renderer.bakedCGImage(for: .idle, isFiveHourOverLimit: true, index: 0, isDark: true)
        #expect(lightOverCG.width == 36 && lightOverCG.height == 36)
        #expect(darkOverCG.width == 36 && darkOverCG.height == 36)
        #expect(lightOverCG.dataProvider?.data != darkOverCG.dataProvider?.data)

        // Verify High Contrast variant produces distinct pixels.
        let stdCruiseCG = renderer.bakedCGImage(for: .cruise, index: 2, isDark: false, highContrast: false)
        let hcCruiseCG = renderer.bakedCGImage(for: .cruise, index: 2, isDark: false, highContrast: true)
        #expect(stdCruiseCG.dataProvider?.data != hcCruiseCG.dataProvider?.data)

        for tier in [BurnTier.cruise, .boost, .overdrive] {
            let activeFrame = renderer.frame(for: tier, index: 0)
            #expect(activeFrame.isTemplate == false)
            #expect(activeFrame.size == NSSize(width: 18, height: 18))
        }

        // Animator: Idle + 5h >= 85% stays non-template at 0 fps!
        let animator = FlameAnimator(
            renderer: renderer,
            initialTier: .idle,
            isFiveHourOverLimit: true,
            reduceMotion: false,
            increaseContrast: false,
            observeSystemNotifications: false
        )
        #expect(animator.isTimerRunning == false)
        #expect(animator.currentFrame.isTemplate == false)

        // Active Boost starts timer.
        animator.update(tier: .boost, isFiveHourOverLimit: false)
        #expect(animator.isTimerRunning == true)

        // Display sleep stops timer at 0 fps; wake resumes active tier.
        animator.setDisplayAsleep(true)
        #expect(animator.isTimerRunning == false)
        animator.setDisplayAsleep(false)
        #expect(animator.isTimerRunning == true)

        // Reduce Motion stops timer and locks static peak keyframes.
        animator.setAccessibilityOptions(reduceMotion: true, increaseContrast: false)
        #expect(animator.isTimerRunning == false)
        #expect(animator.currentFrameIndex == 2)
        animator.update(tier: .overdrive, isFiveHourOverLimit: true)
        #expect(animator.isTimerRunning == false)
        #expect(animator.currentFrameIndex == 3)
        animator.update(tier: .cruise, isFiveHourOverLimit: false)
        #expect(animator.currentFrameIndex == 2)

        // Returning to idle keeps 0 fps even after disabling Reduce Motion.
        animator.update(tier: .idle, isFiveHourOverLimit: false)
        animator.setAccessibilityOptions(reduceMotion: false, increaseContrast: false)
        #expect(animator.isTimerRunning == false)
        #expect(animator.currentFrame.isTemplate == true)
    }
}
