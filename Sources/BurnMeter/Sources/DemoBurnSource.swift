import Foundation

final class DemoBurnSource: UsageDataSource, @unchecked Sendable {
    let identifier: String
    let mode: DemoBoostMode
    let metricMode: MetricMode
    let preset: ThresholdPreset

    private let state = State()

    private actor State {
        var task: Task<Void, Never>?
        var continuations: [UUID: AsyncStream<SourceBatch>.Continuation] = [:]
        var stepCounter = 1_000
        var stopped = false

        func register(id: UUID, continuation: AsyncStream<SourceBatch>.Continuation) -> Bool {
            guard !stopped else {
                continuation.finish()
                return false
            }
            continuations[id] = continuation
            return true
        }

        func remove(id: UUID) {
            continuations.removeValue(forKey: id)
        }

        func setTask(_ newTask: Task<Void, Never>?) {
            task?.cancel()
            task = newTask
        }

        func nextStep() -> Int {
            stepCounter += 1
            return stepCounter
        }

        func broadcast(_ batch: SourceBatch) {
            for c in continuations.values {
                c.yield(batch)
            }
        }

        func stop() {
            stopped = true
            task?.cancel()
            task = nil
            for c in continuations.values {
                c.finish()
            }
            continuations.removeAll()
        }
    }

    init(
        mode: DemoBoostMode,
        metricMode: MetricMode = .net,
        preset: ThresholdPreset? = nil
    ) {
        self.mode = mode
        self.metricMode = metricMode
        self.preset = preset ?? ThresholdPreset.defaultPreset(for: metricMode)
        self.identifier = "demo-\(mode.rawValue)-\(metricMode.rawValue)"
    }

    func eventStream() -> AsyncStream<SourceBatch> {
        let mode = self.mode
        let metricMode = self.metricMode
        let preset = self.preset
        let sourceID = self.identifier
        let state = self.state

        return AsyncStream { continuation in
            let id = UUID()
            Task {
                guard await state.register(id: id, continuation: continuation) else { return }

                let initialEvents = Self.makeInitialEvents(
                    mode: mode,
                    metricMode: metricMode,
                    preset: preset,
                    now: Date()
                )
                continuation.yield(
                    SourceBatch(
                        sourceID: sourceID,
                        events: initialEvents,
                        origin: .initial,
                        malformedLineCount: 0,
                        activeFileCount: initialEvents.isEmpty ? 0 : 2
                    )
                )

                guard let intervalSeconds = Self.liveIntervalSeconds(for: mode) else {
                    return
                }

                let liveTask = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(intervalSeconds))
                        guard !Task.isCancelled else { break }
                        let step = await state.nextStep()
                        let event = Self.makeLiveEvent(
                            mode: mode,
                            metricMode: metricMode,
                            preset: preset,
                            step: step,
                            now: Date()
                        )
                        await state.broadcast(
                            SourceBatch(
                                sourceID: sourceID,
                                events: [event],
                                origin: .liveTail,
                                malformedLineCount: 0,
                                activeFileCount: 2
                            )
                        )
                    }
                }
                await state.setTask(liveTask)
            }

            continuation.onTermination = { _ in
                Task {
                    await state.remove(id: id)
                }
            }
        }
    }

    func refreshNow() async {
        // Demo source pushes synthetic turns on its own schedule.
    }

    func stop() async {
        await state.stop()
    }

    // MARK: - Synthetic Data Profiles

    private static let demoModels = [
        "gemini-4-neon-xhigh",
        "gemini-4-carbon-high",
        "gemini-4-hydrogen-tiered-high",
        "claude-sonnet-5-5-medium",
        "gemini-helium-medium",
        "gemini-pro-orchestrator-neon",
    ]

    static func liveIntervalSeconds(for mode: DemoBoostMode) -> Double? {
        switch mode {
        case .off, .idle: nil
        case .cruise: 4.0
        case .boost: 3.0
        case .overdrive: 2.0
        }
    }

    static func targetRatePerMinute(for mode: DemoBoostMode, preset: ThresholdPreset) -> Double {
        switch mode {
        case .off, .idle: 0
        case .cruise: max(100, preset.cruiseMaxTokPerMin * 0.35)
        case .boost: (preset.cruiseMaxTokPerMin + preset.boostMaxTokPerMin) * 0.5
        case .overdrive: max(100, preset.boostMaxTokPerMin * 1.25)
        }
    }

    static func targetCacheHitRate(for mode: DemoBoostMode) -> Double {
        switch mode {
        case .off, .idle: 0.89
        case .cruise: 0.90
        case .boost: 0.78
        case .overdrive: 0.72
        }
    }

    static func makeTokenSplit(
        activeTokens: Int,
        metricMode: MetricMode,
        cacheHitRate: Double
    ) -> (input: Int, cache: Int, output: Int) {
        let clampedActive = max(2, activeTokens)
        let clampedHit = min(0.97, max(0.0, cacheHitRate))

        switch metricMode {
        case .net:
            let input = max(1, Int((Double(clampedActive) * 0.72).rounded()))
            let output = max(1, clampedActive - input)
            let cache = Int((Double(input) * clampedHit / max(0.01, 1.0 - clampedHit)).rounded())
            return (input, max(0, cache), output)

        case .total:
            let promptTotal = max(2, Int((Double(clampedActive) * 0.92).rounded()))
            let output = max(1, clampedActive - promptTotal)
            let cache = min(promptTotal - 1, Int((Double(promptTotal) * clampedHit).rounded()))
            let input = max(1, promptTotal - cache)
            return (input, max(0, cache), output)
        }
    }

    static func makeInitialEvents(
        mode: DemoBoostMode,
        metricMode: MetricMode = .net,
        preset: ThresholdPreset? = nil,
        now: Date
    ) -> [UsageEvent] {
        guard mode != .off else { return [] }
        let effectivePreset = preset ?? ThresholdPreset.defaultPreset(for: metricMode)
        let cacheHit = targetCacheHitRate(for: mode)

        var events: [UsageEvent] = []
        var step = 1

        func appendEvent(
            secondsAgo: TimeInterval,
            model: String,
            activeTokens: Int
        ) {
            let split = makeTokenSplit(activeTokens: activeTokens, metricMode: metricMode, cacheHitRate: cacheHit)
            let ts = now.addingTimeInterval(-secondsAgo)
            let millis = Int64((ts.timeIntervalSince1970 * 1000.0).rounded())
            events.append(
                UsageEvent(
                    id: "demo:\(mode.rawValue):\(metricMode.rawValue):\(step):\(millis)",
                    timestamp: ts,
                    source: .demo,
                    conversationID: "demo-\(mode.rawValue)",
                    stepIndex: step,
                    rawModel: model,
                    inputTokens: split.input,
                    cacheReadTokens: split.cache,
                    outputTokens: split.output,
                    status: "DONE"
                )
            )
            step += 1
        }

        switch mode {
        case .off:
            return []

        case .idle:
            // Quiet for >4m so BurnTier.idle triggers (0 fps), today total realistic & ~89% cache hit.
            let minuteOffsets = Array(stride(from: 52, through: 4, by: -3))
            let targetTotal = max(Double(minuteOffsets.count * 1_000), Double(effectivePreset.fiveHourTokenBudget) * 0.08)
            let perEvent = max(2, Int((targetTotal / Double(minuteOffsets.count)).rounded()))
            for (idx, mins) in minuteOffsets.enumerated() {
                let model = demoModels[idx % 4]
                appendEvent(secondsAgo: Double(mins * 60), model: model, activeTokens: perEvent)
            }

        case .cruise:
            // Live rate ~= cruiseMax * 0.35, 90% cache hit (Cache Shield + shimmer eligible).
            let targetRate = targetRatePerMinute(for: .cruise, preset: effectivePreset)
            let perLive = max(2, Int((targetRate / 15.0).rounded())) // 15 events/min (4s interval)
            let historyMins = Array(stride(from: 54, through: 2, by: -2))
            let maxHistoryTotal = max(targetRate, Double(effectivePreset.fiveHourTokenBudget) * 0.22 - targetRate)
            let targetPerBucket = min(targetRate * 1.8, maxHistoryTotal / Double(historyMins.count))
            for mins in historyMins {
                let model = demoModels[(mins / 2) % 4]
                let wave = 1.0 + 0.30 * sin(Double(mins) * 0.35)
                let tokens = max(2, Int((targetPerBucket * wave).rounded()))
                appendEvent(secondsAgo: Double(mins * 60), model: model, activeTokens: tokens)
            }
            for (idx, secsAgo) in stride(from: 58.0, through: 2.0, by: -4.0).enumerated() {
                let model = demoModels[idx % 3]
                appendEvent(secondsAgo: secsAgo, model: model, activeTokens: perLive)
            }

        case .boost:
            // Live rate = midpoint(cruiseMax, boostMax), 78% cache hit, 5h budget well below 85%.
            let targetRate = targetRatePerMinute(for: .boost, preset: effectivePreset)
            let perLive = max(2, Int((targetRate / 20.0).rounded())) // 20 events/min (3s interval)
            let historyMins = Array(stride(from: 55, through: 2, by: -1))
            let maxTotal = Double(effectivePreset.fiveHourTokenBudget) * 0.42
            let remaining = max(0, maxTotal - targetRate)
            let avgPerMin = min(targetRate * 0.85, remaining / Double(historyMins.count))
            for mins in historyMins {
                let model = demoModels[mins % 5]
                let ramp = 0.72 + 0.42 * (Double(55 - mins) / 55.0)
                let tokens = max(2, Int((avgPerMin * ramp).rounded()))
                appendEvent(secondsAgo: Double(mins * 60), model: model, activeTokens: tokens)
            }
            for (idx, secsAgo) in stride(from: 59.0, through: 2.0, by: -3.0).enumerated() {
                let model = demoModels[idx % 3]
                appendEvent(secondsAgo: secsAgo, model: model, activeTokens: perLive)
            }

        case .overdrive:
            // Live rate ~= boostMax * 1.25 AND 5h cumulative ~= 89% of budget.
            let targetRate = targetRatePerMinute(for: .overdrive, preset: effectivePreset)
            let perLive = max(2, Int((targetRate / 30.0).rounded())) // 30 events/min (2s interval)
            let liveCount = 30
            let lastMinuteTotal = Double(perLive * liveCount)
            let target5hTotal = Double(effectivePreset.fiveHourTokenBudget) * 0.89
            let remaining = max(0, target5hTotal - lastMinuteTotal)

            // Allocate ~55% of remaining across the 57 buckets in 2..58m for a rich 60m sparkline.
            let historyMins = Array(stride(from: 58, through: 2, by: -1))
            let sparklineShare = min(remaining * 0.55, Double(historyMins.count) * targetRate * 0.80)
            let baseSparkline = sparklineShare / Double(historyMins.count)
            for mins in historyMins {
                let model = demoModels[mins % demoModels.count]
                let wave = 0.82 + 0.36 * abs(sin(Double(mins) * 0.25))
                let tokens = max(2, Int((baseSparkline * wave).rounded()))
                appendEvent(secondsAgo: Double(mins * 60), model: model, activeTokens: tokens)
            }

            // Place the remaining budget inside 90..210m (inside 5h, outside 60m).
            let olderCount = 25
            let olderTotal = max(0, remaining - sparklineShare)
            if olderTotal > 0 {
                let perOlder = max(2, Int((olderTotal / Double(olderCount)).rounded()))
                for idx in 0..<olderCount {
                    let secsAgo = Double(90 * 60 + idx * 5 * 60)
                    let model = demoModels[idx % demoModels.count]
                    appendEvent(secondsAgo: secsAgo, model: model, activeTokens: perOlder)
                }
            }

            for (idx, secsAgo) in stride(from: 59.0, through: 1.0, by: -2.0).enumerated() {
                let model = demoModels[idx % demoModels.count]
                appendEvent(secondsAgo: secsAgo, model: model, activeTokens: perLive)
            }
        }

        return events
    }

    static func makeLiveEvent(
        mode: DemoBoostMode,
        metricMode: MetricMode = .net,
        preset: ThresholdPreset? = nil,
        step: Int,
        now: Date
    ) -> UsageEvent {
        let effectivePreset = preset ?? ThresholdPreset.defaultPreset(for: metricMode)
        let targetRate = targetRatePerMinute(for: mode, preset: effectivePreset)
        let interval = liveIntervalSeconds(for: mode) ?? 4.0
        let eventsPerMin = 60.0 / interval
        let baseActive = max(2, Int((targetRate / eventsPerMin).rounded()))
        let jitter = Double((step % 5) - 2) * 0.05
        let activeTokens = max(2, Int((Double(baseActive) * (1.0 + jitter)).rounded()))

        let split = makeTokenSplit(
            activeTokens: activeTokens,
            metricMode: metricMode,
            cacheHitRate: targetCacheHitRate(for: mode)
        )
        let model = demoModels[step % (mode == .overdrive ? demoModels.count : 4)]
        let millis = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        return UsageEvent(
            id: "demo:\(mode.rawValue):\(metricMode.rawValue):live:\(step):\(millis)",
            timestamp: now,
            source: .demo,
            conversationID: "demo-\(mode.rawValue)",
            stepIndex: step,
            rawModel: model,
            inputTokens: split.input,
            cacheReadTokens: split.cache,
            outputTokens: split.output,
            status: "DONE"
        )
    }
}
