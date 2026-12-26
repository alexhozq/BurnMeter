import Foundation
import Testing
@testable import BurnMeter

@Suite("M3 Services & Calibration Tests")
struct M3ServicesTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeSnapshot(
        asOf: Date,
        ratio: Double,
        displayBurnRate: Double,
        isIdle: Bool = false,
        config: BurnConfig = BurnConfig()
    ) -> DashboardSnapshot {
        let budget = config.fiveHourTokenBudget
        let tokens = Int((Double(budget) * ratio).rounded())
        return DashboardSnapshot(
            asOf: asOf,
            tier: isIdle ? .idle : (ratio >= config.overdriveBudgetRatio || displayBurnRate > config.boostMaxTokPerMin ? .overdrive : .boost),
            burnRate1m: displayBurnRate,
            burnRate5m: displayBurnRate,
            displayBurnRate: isIdle ? 0 : displayBurnRate,
            estimatedCostPerHour: 0,
            lastEventAt: isIdle ? asOf.addingTimeInterval(-300) : asOf.addingTimeInterval(-5),
            isIdle: isIdle,
            isFiveHourOverLimit: ratio >= config.overdriveBudgetRatio,
            sparkline60m: [],
            fiveHourTokens: tokens,
            fiveHourBudget: budget,
            fiveHourUsageRatio: ratio,
            todayTotalThroughput: tokens,
            todayNetUncached: tokens,
            todayDisplayTokens: tokens,
            todayInputTokens: tokens,
            todayCacheReadTokens: 0,
            todayOutputTokens: 0,
            todayCacheHitRate: 0,
            todayEstimatedCost: 0,
            todayCacheSavedCost: 0,
            sevenDayTotalThroughput: tokens,
            sevenDayNetUncached: tokens,
            sevenDayEstimatedCost: 0,
            todayModelBreakdown: [],
            appStepCount: 0,
            cliStepCount: 0,
            demoStepCount: 0,
            malformedLineCount: 0,
            activeFileCount: 0,
            usesFallbackPricing: false
        )
    }

    @Test("OverloadAlertState enforces crossing, re-arm, cooldown, silence gates, and sustained high rate")
    func overloadAlertStateRules() {
        var state = OverloadAlertState()
        var config = BurnConfig()
        config.overloadNotifyCooldownSeconds = 1_800
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Initial backfill at 90% must NOT alert and disarms 85%.
        #expect(
            state.evaluate(
                snapshot: makeSnapshot(asOf: t0, ratio: 0.90, displayBurnRate: 10_000, config: config),
                config: config,
                origin: .initial,
                isDemoMode: false,
                isPopoverVisible: false,
                now: t0
            ) == nil
        )
        #expect(state.isBudget85Armed == false)

        // Subsequent liveTail at 91% stays silent because already disarmed.
        #expect(
            state.evaluate(
                snapshot: makeSnapshot(asOf: t0.addingTimeInterval(10), ratio: 0.91, displayBurnRate: 10_000, config: config),
                config: config,
                origin: .liveTail,
                isDemoMode: false,
                isPopoverVisible: false,
                now: t0.addingTimeInterval(10)
            ) == nil
        )

        // Dip to 82% does NOT re-arm (< 80% required).
        _ = state.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(20), ratio: 0.82, displayBurnRate: 10_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(20)
        )
        #expect(state.isBudget85Armed == false)

        // Dip to 79% re-arms 85%.
        _ = state.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(30), ratio: 0.79, displayBurnRate: 10_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(30)
        )
        #expect(state.isBudget85Armed == true)

        // Crossing 85% fires .budget85.
        let warn = state.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(40), ratio: 0.86, displayBurnRate: 10_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(40)
        )
        #expect(warn?.kind == .budget85)

        // Re-arm and cross again inside 30m cooldown -> blocked.
        _ = state.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(50), ratio: 0.75, displayBurnRate: 10_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(50)
        )
        #expect(
            state.evaluate(
                snapshot: makeSnapshot(asOf: t0.addingTimeInterval(100), ratio: 0.87, displayBurnRate: 10_000, config: config),
                config: config,
                origin: .liveTail,
                isDemoMode: false,
                isPopoverVisible: false,
                now: t0.addingTimeInterval(100)
            ) == nil
        )

        // After cooldown expires and re-armed, fires again.
        _ = state.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(1_900), ratio: 0.75, displayBurnRate: 10_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(1_900)
        )
        let warnAfterCooldown = state.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(1_910), ratio: 0.88, displayBurnRate: 10_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(1_910)
        )
        #expect(warnAfterCooldown?.kind == .budget85)

        // Crossing 100% fires .budget100 and re-arms only below 95%.
        let over = state.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(1_920), ratio: 1.02, displayBurnRate: 10_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(1_920)
        )
        #expect(over?.kind == .budget100)
        #expect(state.isBudget100Armed == false)

        // Silence gates: Demo, Idle, Popover Visible.
        var silentState = OverloadAlertState()
        #expect(
            silentState.evaluate(
                snapshot: makeSnapshot(asOf: t0, ratio: 0.90, displayBurnRate: 10_000, config: config),
                config: config,
                origin: .liveTail,
                isDemoMode: true,
                isPopoverVisible: false,
                now: t0
            ) == nil
        )
        #expect(
            silentState.evaluate(
                snapshot: makeSnapshot(asOf: t0, ratio: 0.90, displayBurnRate: 0, isIdle: true, config: config),
                config: config,
                origin: .liveTail,
                isDemoMode: false,
                isPopoverVisible: false,
                now: t0
            ) == nil
        )
        #expect(
            silentState.evaluate(
                snapshot: makeSnapshot(asOf: t0, ratio: 0.90, displayBurnRate: 10_000, config: config),
                config: config,
                origin: .liveTail,
                isDemoMode: false,
                isPopoverVisible: true,
                now: t0
            ) == nil
        )

        // Sustained high rate (default off -> no alert; enabled -> fires after 60s).
        var rateState = OverloadAlertState()
        config.overloadNotifyOnRate = true
        #expect(
            rateState.evaluate(
                snapshot: makeSnapshot(asOf: t0, ratio: 0.20, displayBurnRate: 80_000, config: config),
                config: config,
                origin: .liveTail,
                isDemoMode: false,
                isPopoverVisible: false,
                now: t0
            ) == nil
        )
        #expect(
            rateState.evaluate(
                snapshot: makeSnapshot(asOf: t0.addingTimeInterval(59), ratio: 0.20, displayBurnRate: 80_000, config: config),
                config: config,
                origin: .liveTail,
                isDemoMode: false,
                isPopoverVisible: false,
                now: t0.addingTimeInterval(59)
            ) == nil
        )
        let rateAlert = rateState.evaluate(
            snapshot: makeSnapshot(asOf: t0.addingTimeInterval(61), ratio: 0.20, displayBurnRate: 80_000, config: config),
            config: config,
            origin: .liveTail,
            isDemoMode: false,
            isPopoverVisible: false,
            now: t0.addingTimeInterval(61)
        )
        #expect(rateAlert?.kind == .highRate)
    }

    @Test("Non-.app bundle guards keep OverloadNotifier and LaunchAtLoginManager crash-free")
    @MainActor
    func nonAppBundleGuards() async {
        let notifier = OverloadNotifier()
        #expect(notifier.isSupported == false)
        #expect(notifier.authStatus == .unsupported)
        #expect(await notifier.enableAndAuthorize() == false)
        await notifier.refreshAuthorizationStatus()
        #expect(notifier.authStatus == .unsupported)

        let login = LaunchAtLoginManager()
        #expect(login.isRunningFromAppBundle == false)
        #expect(login.status == .unsupportedInDevBinary)
        login.setEnabled(true)
        #expect(login.status == .unsupportedInDevBinary)
    }

    @Test("DemoBurnSource hits exact tiers under both default Net and Total presets")
    func demoBurnSourceCalibration() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let aggregator = BurnAggregator(calendar: utcCalendar)

        for metricMode in [MetricMode.net, MetricMode.total] {
            var config = BurnConfig()
            config.metricMode = metricMode
            let preset = config.activePreset

            let idleEvents = DemoBurnSource.makeInitialEvents(mode: .idle, metricMode: metricMode, preset: preset, now: now)
            let idleSnap = aggregator.aggregate(events: idleEvents, now: now, config: config)
            #expect(idleSnap.tier == .idle)
            #expect(idleSnap.isIdle == true)

            let cruiseEvents = DemoBurnSource.makeInitialEvents(mode: .cruise, metricMode: metricMode, preset: preset, now: now)
            let cruiseSnap = aggregator.aggregate(events: cruiseEvents, now: now, config: config)
            #expect(cruiseSnap.tier == .cruise)
            #expect(cruiseSnap.todayCacheHitRate >= 0.85)

            let boostEvents = DemoBurnSource.makeInitialEvents(mode: .boost, metricMode: metricMode, preset: preset, now: now)
            let boostSnap = aggregator.aggregate(events: boostEvents, now: now, config: config)
            #expect(boostSnap.tier == .boost)

            let overdriveEvents = DemoBurnSource.makeInitialEvents(mode: .overdrive, metricMode: metricMode, preset: preset, now: now)
            let overdriveSnap = aggregator.aggregate(events: overdriveEvents, now: now, config: config)
            #expect(overdriveSnap.tier == .overdrive)
            #expect(overdriveSnap.fiveHourUsageRatio >= 0.85 && overdriveSnap.fiveHourUsageRatio <= 0.95)
        }
    }

    @Test("TurnBurstGate suppresses non-live/hidden/stale turns and coalesces within 850ms")
    func turnBurstGateCoalescingAndSuppression() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let config = BurnConfig() // Default Net heavyTurnTokens = 25_000
        var gate = TurnBurstGate()

        func event(tokens: Int, age: TimeInterval) -> UsageEvent {
            UsageEvent(
                id: UUID().uuidString,
                timestamp: now.addingTimeInterval(-age),
                source: .app,
                conversationID: "conv",
                stepIndex: 1,
                rawModel: "gemini-4-neon-xhigh",
                inputTokens: tokens,
                cacheReadTokens: 0,
                outputTokens: 0,
                status: "DONE"
            )
        }

        // Suppressed origins & conditions.
        #expect(gate.ingest(events: [event(tokens: 10_000, age: 1)], origin: .initial, isPopoverVisible: true, config: config, now: now, modelNameProvider: { $0 }) == nil)
        #expect(gate.ingest(events: [event(tokens: 10_000, age: 1)], origin: .manualRefresh, isPopoverVisible: true, config: config, now: now, modelNameProvider: { $0 }) == nil)
        #expect(gate.ingest(events: [event(tokens: 10_000, age: 1)], origin: .sourceToggle, isPopoverVisible: true, config: config, now: now, modelNameProvider: { $0 }) == nil)
        #expect(gate.ingest(events: [event(tokens: 10_000, age: 1)], origin: .liveTail, isPopoverVisible: false, config: config, now: now, modelNameProvider: { $0 }) == nil)
        #expect(gate.ingest(events: [event(tokens: 10_000, age: 65)], origin: .liveTail, isPopoverVisible: true, config: config, now: now, modelNameProvider: { $0 }) == nil)

        // First live turn inside window.
        let b1 = gate.ingest(events: [event(tokens: 12_000, age: 1)], origin: .liveTail, isPopoverVisible: true, config: config, now: now, modelNameProvider: { $0 })
        #expect(b1?.tokens == 12_000)
        #expect(b1?.isHeavyTurn == false)

        // Second live turn 400ms later coalesces into 1 burst and crosses heavyTurn (25k).
        let b2 = gate.ingest(events: [event(tokens: 15_000, age: 1)], origin: .liveTail, isPopoverVisible: true, config: config, now: now.addingTimeInterval(0.4), modelNameProvider: { $0 })
        #expect(b2?.tokens == 27_000)
        #expect(b2?.isHeavyTurn == true)
        #expect(gate.activeBurst?.tokens == 27_000)

        // Turn 900ms after window start creates a fresh non-merged burst.
        let b3 = gate.ingest(events: [event(tokens: 3_000, age: 1)], origin: .liveTail, isPopoverVisible: true, config: config, now: now.addingTimeInterval(0.9), modelNameProvider: { $0 })
        #expect(b3?.tokens == 3_000)
        #expect(b3?.isHeavyTurn == false)
    }
}
