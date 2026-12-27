import AppKit
import Foundation
import Observation

enum PopoverRoute: Sendable, Equatable {
    case dashboard
    case settings
    case pricingEditor
    case providerDetail(providerID: String)
    case newCustomProvider
}

struct TurnBurstGate: Sendable, Equatable {
    let coalesceWindowSeconds: TimeInterval
    let maxEventAgeSeconds: TimeInterval
    private(set) var activeBurst: TurnBurst?

    init(
        coalesceWindowSeconds: TimeInterval = 0.85,
        maxEventAgeSeconds: TimeInterval = 60.0
    ) {
        self.coalesceWindowSeconds = coalesceWindowSeconds
        self.maxEventAgeSeconds = maxEventAgeSeconds
    }

    mutating func ingest(
        events: [UsageEvent],
        origin: BatchOrigin,
        isPopoverVisible: Bool,
        config: BurnConfig,
        now: Date,
        modelNameProvider: (String) -> String
    ) -> TurnBurst? {
        guard origin == .liveTail, isPopoverVisible, !events.isEmpty else {
            return nil
        }

        let freshEvents = events.filter { event in
            let age = now.timeIntervalSince(event.timestamp)
            return age < maxEventAgeSeconds
        }
        guard !freshEvents.isEmpty else {
            return nil
        }

        let delta = freshEvents.reduce(0) { $0 + config.activeTokens(for: $1) }
        guard delta > 0 else {
            return nil
        }

        let latestModelName = freshEvents.last.map { modelNameProvider($0.rawModel) } ?? "Turn"
        let heavyThreshold = config.activePreset.heavyTurnTokens

        if let existing = activeBurst,
           now.timeIntervalSince(existing.createdAt) < coalesceWindowSeconds {
            let combinedTokens = existing.tokens + delta
            let merged = TurnBurst(
                id: UUID(),
                tokens: combinedTokens,
                modelName: latestModelName,
                createdAt: existing.createdAt,
                isHeavyTurn: combinedTokens >= heavyThreshold
            )
            activeBurst = merged
            return merged
        }

        let fresh = TurnBurst(
            id: UUID(),
            tokens: delta,
            modelName: latestModelName,
            createdAt: now,
            isHeavyTurn: delta >= heavyThreshold
        )
        activeBurst = fresh
        return fresh
    }

    mutating func clear(id: UUID? = nil) {
        if let id {
            if activeBurst?.id == id {
                activeBurst = nil
            }
        } else {
            activeBurst = nil
        }
    }
}

@MainActor
@Observable
final class AppState {
    let quotas = QuotaStore()
    static let shared = AppState()

    private static let configDefaultsKey = "BurnMeter.config.v2"
    private static let legacyConfigDefaultsKey = "BurnMeter.config.v1"

    var config: BurnConfig
    var sourceFilter: SourceFilter = .all
    var selectedModelKey: String?
    var demoMode: DemoBoostMode = .off
    var isPopoverVisible: Bool = false
    var activePopoverRoute: PopoverRoute = .dashboard
    var focusDeepSeekSettings: Bool = false

    private(set) var pricingCatalog: PricingCatalog
    private(set) var snapshot: DashboardSnapshot
    private(set) var activeBurst: TurnBurst?
    private(set) var pricingStatusMessage: String?
    private(set) var shieldShimmerTrigger: Int = 0

    let flameAnimator = FlameAnimator()
    let overloadNotifier = OverloadNotifier()
    let launchAtLogin = LaunchAtLoginManager()

    private var aggregator: BurnAggregator
    private let antigravitySource: AntigravitySource
    private var demoSource: DemoBurnSource?
    private var tierHysteresis = BurnTierHysteresis()
    private var burstGate = TurnBurstGate()
    private var lastLoadedPricingMTime: Date?
    private var lastShieldShimmerAt: Date?

    private var realEventsByID: [String: UsageEvent] = [:]
    private var demoEventsByID: [String: UsageEvent] = [:]
    private var malformedLineCount: Int = 0
    private var activeFileCount: Int = 0
    private var wasSettledIdle: Bool = true

    private var hasStarted = false
    private var realStreamTask: Task<Void, Never>?
    private var demoStreamTask: Task<Void, Never>?
    private var windowTickTask: Task<Void, Never>?
    private var burstClearTask: Task<Void, Never>?
    private var openShimmerTask: Task<Void, Never>?

    init() {
        let loadedConfig = Self.loadConfig()
        let catalog = PricingCatalog.load()
        self.config = loadedConfig
        self.pricingCatalog = catalog
        self.lastLoadedPricingMTime = PricingCatalog.overrideFileModificationDate()
        self.aggregator = BurnAggregator(pricingCatalog: catalog)
        self.snapshot = .empty(now: Date(), config: loadedConfig)
        self.antigravitySource = AntigravitySource(
            watchApp: loadedConfig.watchAppLogs,
            watchCLI: loadedConfig.watchCLILogs
        )
    }

    var menuBarText: String? {
        switch config.displayMode {
        case .minimal:
            return nil
        case .compact:
            if snapshot.isIdle {
                return snapshot.todayDisplayTokens == 0
                    ? "0"
                    : "\(TokenFormatter.compactCount(snapshot.todayDisplayTokens))/d"
            }
            return TokenFormatter.compactRate(snapshot.displayBurnRate)
        case .geek:
            let cost = TokenFormatter.currency(snapshot.todayEstimatedCost)
            if snapshot.isIdle {
                let idlePart = snapshot.todayDisplayTokens == 0
                    ? "0"
                    : "\(TokenFormatter.compactCount(snapshot.todayDisplayTokens))/d"
                return "\(idlePart) · \(cost)"
            }
            return "\(TokenFormatter.compactRate(snapshot.displayBurnRate)) · \(cost)"
        }
    }

    var effectiveSourceFilter: SourceFilter {
        demoMode == .off ? sourceFilter : .all
    }

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true

        realStreamTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.antigravitySource.eventStream()
            for await batch in stream {
                guard !Task.isCancelled else { break }
                self.handleRealBatch(batch)
            }
        }

        startAdaptiveTickLoop()
    }

    func stop() {
        hasStarted = false
        realStreamTask?.cancel()
        realStreamTask = nil
        demoStreamTask?.cancel()
        demoStreamTask = nil
        windowTickTask?.cancel()
        windowTickTask = nil
        burstClearTask?.cancel()
        burstClearTask = nil
        openShimmerTask?.cancel()
        openShimmerTask = nil
        flameAnimator.stop()

        let source = antigravitySource
        let activeDemo = demoSource
        demoSource = nil
        Task {
            await source.stop()
            await activeDemo?.stop()
        }
    }

    // MARK: - Popover Lifecycle & Navigation

    func onPopoverAppear() {
        isPopoverVisible = true

        let diskMTime = PricingCatalog.overrideFileModificationDate()
        if diskMTime != lastLoadedPricingMTime {
            reloadPricing(silent: true)
        }

        launchAtLogin.refreshStatus()
        Task { [weak self] in
            await self?.overloadNotifier.refreshAuthorizationStatus()
        }

        openShimmerTask?.cancel()
        openShimmerTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.triggerShieldShimmer(now: Date())
        }
    }

    func onPopoverDisappear() {
        isPopoverVisible = false
        activePopoverRoute = .dashboard
        focusDeepSeekSettings = false
        openShimmerTask?.cancel()
        openShimmerTask = nil
        burstClearTask?.cancel()
        burstClearTask = nil
        burstGate.clear()
        activeBurst = nil
    }

    func navigateTo(_ route: PopoverRoute, focusDeepSeek: Bool = false) {
        if route == .settings {
            focusDeepSeekSettings = focusDeepSeek
            launchAtLogin.refreshStatus()
            Task { [weak self] in
                await self?.overloadNotifier.refreshAuthorizationStatus()
            }
        } else {
            focusDeepSeekSettings = false
        }
        activePopoverRoute = route
    }

    // MARK: - Actions

    func refreshNow() {
        let source = antigravitySource
        Task { [weak self] in
            await source.refreshNow()
            await MainActor.run {
                _ = self?.recomputeSnapshot()
            }
        }
    }

    func setDemoMode(_ newMode: DemoBoostMode) {
        guard newMode != demoMode else { return }
        demoMode = newMode
        selectedModelKey = nil
        clearActiveBurst()

        demoStreamTask?.cancel()
        demoStreamTask = nil
        if let oldDemo = demoSource {
            demoSource = nil
            Task { await oldDemo.stop() }
        }
        demoEventsByID.removeAll()

        if newMode == .off {
            recomputeSnapshot(bypassHysteresis: true)
            return
        }

        let newSource = DemoBurnSource(
            mode: newMode,
            metricMode: config.metricMode,
            preset: config.activePreset
        )
        demoSource = newSource
        demoStreamTask = Task { [weak self] in
            let stream = newSource.eventStream()
            for await batch in stream {
                guard !Task.isCancelled, let self else { break }
                self.handleDemoBatch(batch)
            }
        }
    }

    func setSourceFilter(_ filter: SourceFilter) {
        guard sourceFilter != filter else { return }
        sourceFilter = filter
        recomputeSnapshot()
    }

    func toggleModelFilter(_ normalizedKey: String) {
        if selectedModelKey == normalizedKey {
            selectedModelKey = nil
        } else {
            selectedModelKey = normalizedKey
        }
        recomputeSnapshot()
    }

    func clearModelFilter() {
        selectedModelKey = nil
        recomputeSnapshot()
    }

    func updateConfig(_ mutate: (inout BurnConfig) -> Void) {
        let oldWatchApp = config.watchAppLogs
        let oldWatchCLI = config.watchCLILogs
        let oldMetricMode = config.metricMode
        let oldActivePreset = config.activePreset

        mutate(&config)
        Self.saveConfig(config)

        if oldWatchApp != config.watchAppLogs || oldWatchCLI != config.watchCLILogs {
            let watchApp = config.watchAppLogs
            let watchCLI = config.watchCLILogs
            let source = antigravitySource
            Task { [weak self] in
                await source.setEnabledSources(watchApp: watchApp, watchCLI: watchCLI)
                await MainActor.run {
                    guard let self else { return }
                    self.realEventsByID = self.realEventsByID.filter { _, event in
                        (event.source == .app && watchApp) || (event.source == .cli && watchCLI)
                    }
                    self.recomputeSnapshot()
                }
            }
        }

        let presetOrModeChanged = (oldMetricMode != config.metricMode) || (oldActivePreset != config.activePreset)
        if demoMode != .off && presetOrModeChanged {
            rebuildActiveDemoSource()
            return
        }

        recomputeSnapshot(bypassHysteresis: presetOrModeChanged)
    }

    func openOrCreatePricingOverride() {
        let url = PricingCatalog.defaultOverrideURL
        do {
            try PricingCatalog.ensureOverrideTemplateExists(at: url)
            lastLoadedPricingMTime = PricingCatalog.overrideFileModificationDate(at: url)
            NSWorkspace.shared.open(url)
            pricingStatusMessage = "已打开 pricing.json"
        } catch {
            pricingStatusMessage = "创建失败：\(error.localizedDescription)"
        }
    }

    func reloadPricing(silent: Bool = false) {
        let catalog = PricingCatalog.load()
        self.pricingCatalog = catalog
        self.lastLoadedPricingMTime = PricingCatalog.overrideFileModificationDate()
        self.aggregator = BurnAggregator(pricingCatalog: catalog)
        if !silent {
            if catalog.validationWarnings.isEmpty {
                self.pricingStatusMessage = "已重新加载定价配置"
            } else {
                self.pricingStatusMessage = "已加载（\(catalog.validationWarnings.count) 条回退警告）"
            }
        }
        recomputeSnapshot()
    }

    // MARK: - Private

    private func rebuildActiveDemoSource() {
        let mode = demoMode
        guard mode != .off else { return }
        clearActiveBurst()

        demoStreamTask?.cancel()
        demoStreamTask = nil
        if let oldDemo = demoSource {
            demoSource = nil
            Task { await oldDemo.stop() }
        }
        demoEventsByID.removeAll()

        let newSource = DemoBurnSource(
            mode: mode,
            metricMode: config.metricMode,
            preset: config.activePreset
        )
        demoSource = newSource
        demoStreamTask = Task { [weak self] in
            let stream = newSource.eventStream()
            for await batch in stream {
                guard !Task.isCancelled, let self else { break }
                self.handleDemoBatch(batch)
            }
        }
    }

    private func handleRealBatch(_ batch: SourceBatch) {
        let now = Date()
        var newlyAdded: [UsageEvent] = []
        for event in batch.events where realEventsByID[event.id] == nil {
            realEventsByID[event.id] = event
            newlyAdded.append(event)
        }
        malformedLineCount = batch.malformedLineCount
        activeFileCount = batch.activeFileCount
        pruneExpired(in: &realEventsByID, now: now)

        if demoMode == .off {
            let effectiveSnapshot = recomputeSnapshot(now: now)
            overloadNotifier.evaluate(
                snapshot: effectiveSnapshot,
                config: config,
                origin: batch.origin,
                isDemoMode: false,
                isPopoverVisible: isPopoverVisible,
                now: now
            )
            if batch.origin == .liveTail && !newlyAdded.isEmpty {
                ingestBurst(events: newlyAdded, origin: .liveTail, now: now)
                triggerShieldShimmer(now: now)
            }
        }
    }

    private func handleDemoBatch(_ batch: SourceBatch) {
        let now = Date()
        var newlyAdded: [UsageEvent] = []
        for event in batch.events where demoEventsByID[event.id] == nil {
            demoEventsByID[event.id] = event
            newlyAdded.append(event)
        }
        pruneExpired(in: &demoEventsByID, now: now)

        if demoMode != .off {
            recomputeSnapshot(now: now, bypassHysteresis: batch.origin == .initial)
            if batch.origin == .liveTail && !newlyAdded.isEmpty {
                ingestBurst(events: newlyAdded, origin: .liveTail, now: now)
                triggerShieldShimmer(now: now)
            }
        }
    }

    private func pruneExpired(in map: inout [String: UsageEvent], now: Date) {
        let cutoff = now.addingTimeInterval(-7 * 86_400)
        map = map.filter { $0.value.timestamp >= cutoff }
    }

    @discardableResult
    private func recomputeSnapshot(
        now: Date = Date(),
        bypassHysteresis: Bool = false
    ) -> DashboardSnapshot {
        let isDemo = demoMode != .off
        let events = Array((isDemo ? demoEventsByID : realEventsByID).values)
        let filter = isDemo ? SourceFilter.all : sourceFilter

        let rawSnapshot = aggregator.aggregate(
            events: events,
            now: now,
            config: config,
            sourceFilter: filter,
            selectedModelKey: selectedModelKey,
            malformedLineCount: isDemo ? 0 : malformedLineCount,
            activeFileCount: isDemo ? 2 : activeFileCount
        )

        let effectiveTier: BurnTier
        if bypassHysteresis {
            tierHysteresis.reset(to: rawSnapshot.tier)
            effectiveTier = rawSnapshot.tier
        } else {
            effectiveTier = tierHysteresis.update(
                rawTier: rawSnapshot.tier,
                effectiveRate: rawSnapshot.displayBurnRate,
                preset: config.activePreset,
                isIdle: rawSnapshot.isIdle,
                isFiveHourOverLimit: rawSnapshot.isFiveHourOverLimit,
                now: now
            )
        }

        let effectiveSnapshot = rawSnapshot.withTier(effectiveTier)
        let nowSettledIdle = effectiveSnapshot.isIdle && !tierHysteresis.hasPendingDownshift
        let wokeFromIdle = wasSettledIdle && !nowSettledIdle
        wasSettledIdle = nowSettledIdle

        snapshot = effectiveSnapshot
        flameAnimator.update(
            tier: effectiveSnapshot.tier,
            isFiveHourOverLimit: effectiveSnapshot.isFiveHourOverLimit
        )

        // [P2-1] Restart tick loop immediately on Idle -> Active transition
        // so decay ticks do not stall for up to 59s inside an idle sleep.
        if wokeFromIdle && hasStarted {
            startAdaptiveTickLoop()
        }

        return effectiveSnapshot
    }

    private func ingestBurst(events: [UsageEvent], origin: BatchOrigin, now: Date) {
        let catalog = pricingCatalog
        guard let burst = burstGate.ingest(
            events: events,
            origin: origin,
            isPopoverVisible: isPopoverVisible,
            config: config,
            now: now,
            modelNameProvider: { catalog.normalize($0).displayName }
        ) else {
            return
        }

        activeBurst = burst
        burstClearTask?.cancel()
        let burstID = burst.id
        burstClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled, let self else { return }
            self.burstGate.clear(id: burstID)
            if self.activeBurst?.id == burstID {
                self.activeBurst = nil
            }
        }
    }

    private func clearActiveBurst() {
        burstClearTask?.cancel()
        burstClearTask = nil
        burstGate.clear()
        activeBurst = nil
    }

    private func triggerShieldShimmer(now: Date) {
        guard isPopoverVisible,
              !snapshot.isIdle,
              snapshot.todayCacheHitRate >= 0.85,
              snapshot.todayCacheReadTokens > 0 else {
            return
        }
        if let last = lastShieldShimmerAt, now.timeIntervalSince(last) < 10.0 {
            return
        }
        lastShieldShimmerAt = now
        shieldShimmerTrigger += 1
    }

    private func startAdaptiveTickLoop() {
        windowTickTask?.cancel()
        windowTickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                // Active or pending-downshift ticks every 2s (or 1s during 5s hysteresis hold)
                // so rates decay and downshifts fire promptly; settled idle sleeps 60s.
                let interval: Duration
                if self.tierHysteresis.hasPendingDownshift {
                    interval = .seconds(1)
                } else if self.snapshot.isIdle {
                    interval = .seconds(60)
                } else {
                    interval = .seconds(2)
                }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                self.recomputeSnapshot()
            }
        }
    }

    private static func loadConfig() -> BurnConfig {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: configDefaultsKey),
           let decoded = try? JSONDecoder().decode(BurnConfig.self, from: data) {
            return decoded
        }

        // Selective upgrade from v1: carry over only non-threshold preferences
        // so legacy Total 2M / 8k / 30k defaults cannot contaminate M3 Net defaults.
        var migrated = BurnConfig()
        if let legacyData = defaults.data(forKey: legacyConfigDefaultsKey),
           let legacyJSON = (try? JSONSerialization.jsonObject(with: legacyData)) as? [String: Any] {
            if let modeRaw = legacyJSON["displayMode"] as? String,
               let mode = MenuBarDisplayMode(rawValue: modeRaw) {
                migrated.displayMode = mode
            }
            if let watchApp = legacyJSON["watchAppLogs"] as? Bool {
                migrated.watchAppLogs = watchApp
            }
            if let watchCLI = legacyJSON["watchCLILogs"] as? Bool {
                migrated.watchCLILogs = watchCLI
            }
        }
        saveConfig(migrated)
        return migrated
    }

    private static func saveConfig(_ config: BurnConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: configDefaultsKey)
        }
    }
}
