import AppKit
import Charts
import SwiftUI

struct PopoverView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(PanelKey.theme) private var theme = PanelTheme.system
    @AppStorage(PanelKey.opacity) private var panelOpacity = 0.85
    @AppStorage(PanelKey.corner) private var corner = PanelCorner.topRight
    @AppStorage(PanelKey.locked) private var locked = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var showQuotas: Bool
    @State private var hoveredBucket: SparklineBucket?
    @State private var isModelsExpanded = false

    init(appState: AppState, initialShowQuotas: Bool = true) {
        self.appState = appState
        self._showQuotas = State(initialValue: initialShowQuotas)
    }

    private var snapshot: DashboardSnapshot { appState.snapshot }

    private var selectedModelRow: ModelBreakdownRow? {
        guard let key = appState.selectedModelKey else { return nil }
        return snapshot.todayModelBreakdown.first(where: { $0.modelInfo.normalizedKey == key })
    }

    private var sparklineStrokeColor: Color {
        if selectedModelRow != nil {
            return .accentColor
        }
        if snapshot.tier == .overdrive {
            return NativeStyle.meterCritical
        }
        return Color.primary.opacity(0.78)
    }

    var body: some View {
        Group {
            switch appState.activePopoverRoute {
            case .dashboard:
                dashboardContent
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            case .settings:
                SettingsView(appState: appState)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            case .pricingEditor:
                PricingEditorView(appState: appState)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            case .providerDetail(let providerID):
                QuotaConnectionsView(appState: appState, providerID: providerID, isNewCustom: false)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            case .newCustomProvider:
                QuotaConnectionsView(appState: appState, providerID: nil, isNewCustom: true)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(width: 340)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(nsColor: .windowBackgroundColor)
                    .opacity(reduceTransparency ? 1 : min(1, max(0.35, panelOpacity)))
            }
            .allowsHitTesting(false)
        }
        .background(PanelPlacement(corner: $corner, locked: locked))
        .preferredColorScheme(theme.scheme)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: appState.activePopoverRoute)
        .onAppear {
            appState.onPopoverAppear()
        }
        .onDisappear {
            hoveredBucket = nil
            isModelsExpanded = false
            appState.onPopoverDisappear()
        }
    }

    // MARK: - Dashboard

    private var dashboardContent: some View {
        VStack(alignment: .leading, spacing: showQuotas ? NativeStyle.sectionSpacing : 12) {
            VStack(alignment: .leading, spacing: 10) {
                headerSection
                Picker("页面", selection: $showQuotas) {
                    Text("剩余额度").tag(true)
                    Text("消耗统计").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.regular)
            }

            if showQuotas {
                SubscriptionQuotaView(
                    store: appState.quotas,
                    onOpenSettings: { appState.navigateTo(.settings) },
                    onOpenProviderDetail: { id in appState.navigateTo(.providerDetail(providerID: id)) }
                )
            } else {
                if appState.demoMode != .off {
                    demoBanner
                }
                heroClusterCard
                sparklineAndBudgetCard
                modelBreakdownSection
                footerSection
            }
        }
        .padding(.horizontal, NativeStyle.outerPaddingH)
        .padding(.vertical, NativeStyle.outerPaddingV)
    }

    // MARK: - [1] Header (26 pt)

    private var headerSection: some View {
        HStack(spacing: 6) {
            Image(nsImage: appState.flameAnimator.currentFrame)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 14, height: 14)

            Text("BurnMeter")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .overlay(PanelPlacement(corner: $corner, locked: locked, handle: true))
                .help(locked ? "当前位置已锁定" : "拖动标题可切换停靠角落")

            NativeIconButton(systemImage: locked ? "lock.fill" : "lock.open",
                             tooltip: locked ? "解锁位置" : "锁定当前位置") {
                locked.toggle()
            }

            NativeIconButton(
                systemImage: "arrow.clockwise",
                tooltip: showQuotas ? "刷新额度" : "刷新本地日志 (⌘R)",
                isDisabled: showQuotas && appState.quotas.agBusy
            ) {
                if showQuotas {
                    appState.quotas.refresh(force: true)
                } else {
                    appState.refreshNow()
                }
            }
            .keyboardShortcut("r", modifiers: .command)

            NativeIconButton(
                systemImage: "gearshape",
                tooltip: "打开设置 (⌘,)"
            ) {
                appState.navigateTo(.settings)
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        .frame(height: 26)
    }

    // MARK: - [2] Conditional Demo Banner

    private var demoBanner: some View {
        HStack {
            Text("模拟试烧 · \(appState.demoMode.label)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.orange)
            Spacer()
            Button("退出") {
                appState.setDemoMode(.off)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .buttonStyle(.plain)
        }
        .nativeGroupContainer(colorScheme: colorScheme, paddingH: 12, paddingV: 7)
    }

    // MARK: - [3] Hero Summary Card

    private var heroClusterCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(TokenFormatter.compactCount(snapshot.displayBurnRate))
                            .font(.system(size: 26, weight: .semibold))
                            .monospacedDigit()
                            .tracking(-0.5)
                            .foregroundStyle(snapshot.isIdle ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                            .contentTransition(.numericText(value: snapshot.displayBurnRate))
                        Text("tok/min")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                    .overlay(alignment: .topTrailing) {
                        if let burst = appState.activeBurst {
                            TurnBurstLabel(
                                burst: burst,
                                reduceMotion: reduceMotion
                            )
                            .allowsHitTesting(false)
                        }
                    }

                    if snapshot.isIdle {
                        Text(idleSubtitle)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("5m 均 \(TokenFormatter.compactRate(snapshot.burnRate5m)) · \(TokenFormatter.currency(snapshot.estimatedCostPerHour))/hr")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 10)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(snapshot.usesFallbackPricing ? "今日预估*" : "今日预估")
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .help("参考 API 折合价；可在设置中编辑 pricing.json 覆盖")
                    Text(TokenFormatter.currency(snapshot.todayEstimatedCost))
                        .font(.system(size: 16, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText(value: snapshot.todayEstimatedCost))
                }
            }

            Divider()
                .opacity(NativeStyle.dividerOpacity(for: colorScheme))

            HStack(spacing: 6) {
                Text(statusSummaryText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(statusSummaryColor)
                    .lineLimit(1)
                    .help(alternateMetricSummary)

                Spacer(minLength: 4)

                Text(cacheSummaryText)
                    .font(.system(size: 10.5, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .help(alternateMetricSummary)
            }
        }
        .nativeGroupContainer(colorScheme: colorScheme)
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: snapshot.displayBurnRate)
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: snapshot.todayEstimatedCost)
    }

    private var idleSubtitle: String {
        let today = TokenFormatter.compactCount(snapshot.todayDisplayTokens)
        guard let last = snapshot.lastEventAt else {
            return "熄火待机 · 今日 \(today) · 暂无记录"
        }
        let elapsed = max(0, snapshot.asOf.timeIntervalSince(last))
        let mins = Int(elapsed / 60.0)
        if mins < 60 {
            return "熄火待机 · 今日 \(today) · 上次活跃 \(max(1, mins))m 前"
        }
        let hours = mins / 60
        return "熄火待机 · 今日 \(today) · 上次活跃 \(hours)h 前"
    }

    private var statusSummaryText: String {
        let modeText = appState.config.metricMode == .net ? "净新增" : "总吞吐"
        if snapshot.isIdle && snapshot.isFiveHourOverLimit {
            return "待机 · 5h 超限"
        }
        return "\(snapshot.tier.statusLabel) · \(modeText)"
    }

    private var statusSummaryColor: Color {
        if snapshot.isFiveHourOverLimit || snapshot.tier == .overdrive {
            return NativeStyle.meterCritical
        }
        return .secondary
    }

    private var cacheSummaryText: String {
        if snapshot.todayCacheReadTokens > 0 {
            return "缓存命中 \(TokenFormatter.percent(snapshot.todayCacheHitRate)) · 省 \(TokenFormatter.currency(snapshot.todayCacheSavedCost))"
        }
        return "缓存命中 0%"
    }

    private var alternateMetricSummary: String {
        if appState.config.metricMode == .net {
            return "当前口径：净新增 (input+output) · 今日总吞吐 \(TokenFormatter.compactCount(snapshot.todayTotalThroughput))"
        }
        return "当前口径：总吞吐 · 今日净新增 \(TokenFormatter.compactCount(snapshot.todayNetUncached))"
    }

    // MARK: - [4] 60m Sparkline + 5h Window Card

    private var sparklineAndBudgetCard: some View {
        let peak = snapshot.sparkline60m.map(\.totalTokens).max() ?? 0
        let nonZeroPoints = snapshot.sparkline60m.filter { $0.totalTokens > 0 }
        let yMax = max(1.0, Double(peak))
        let strokeColor = sparklineStrokeColor

        return VStack(alignment: .leading, spacing: 8) {
            // Fixed 16pt chart header slot (zero jitter on hover)
            HStack(spacing: 6) {
                if let hovered = hoveredBucket {
                    HStack(spacing: 4) {
                        Text("\(Self.minuteFormatter.string(from: hovered.minuteStart)) · \(TokenFormatter.compactCount(hovered.totalTokens)) tok")
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        if let modelName = hovered.dominantModelName {
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(modelName)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                } else {
                    Text("近 60 分钟燃速")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    if let selected = selectedModelRow {
                        Button {
                            appState.clearModelFilter()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .medium))
                                Text(selected.modelInfo.displayName)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    } else if peak > 0 {
                        Text("峰值 \(TokenFormatter.compactRate(Double(peak)))")
                            .font(.system(size: 10.5, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(height: 16, alignment: .leading)

            VStack(spacing: 2) {
                ZStack {
                    Chart(snapshot.sparkline60m) { bucket in
                        RuleMark(y: .value("Mid", yMax * 0.5))
                            .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                            .foregroundStyle(Color(nsColor: .separatorColor).opacity(0.35))

                        AreaMark(
                            x: .value("Time", bucket.minuteStart),
                            y: .value("Tokens", bucket.totalTokens)
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    strokeColor.opacity(0.14),
                                    strokeColor.opacity(0.0),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Time", bucket.minuteStart),
                            y: .value("Tokens", bucket.totalTokens)
                        )
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .foregroundStyle(strokeColor)

                        if nonZeroPoints.count == 1 && bucket.id == nonZeroPoints[0].id {
                            PointMark(
                                x: .value("Time", bucket.minuteStart),
                                y: .value("Tokens", bucket.totalTokens)
                            )
                            .symbolSize(22)
                            .foregroundStyle(strokeColor)
                        }

                        if let hovered = hoveredBucket, hovered.id == bucket.id {
                            RuleMark(x: .value("Selected", hovered.minuteStart))
                                .foregroundStyle(Color.primary.opacity(0.24))
                                .lineStyle(StrokeStyle(lineWidth: 0.75))

                            PointMark(
                                x: .value("Time", hovered.minuteStart),
                                y: .value("Tokens", hovered.totalTokens)
                            )
                            .symbol {
                                Circle()
                                    .fill(strokeColor)
                                    .frame(width: 5, height: 5)
                                    .overlay(
                                        Circle()
                                            .stroke(colorScheme == .dark ? Color.black : Color.white, lineWidth: 1.5)
                                    )
                            }
                        }
                    }
                    .chartYScale(domain: 0 ... yMax)
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartOverlay { proxy in
                        GeometryReader { geometry in
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        guard let plotFrame = proxy.plotFrame else { return }
                                        let plotOriginX = geometry[plotFrame].origin.x
                                        let xPos = location.x - plotOriginX
                                        guard xPos >= 0, xPos <= geometry[plotFrame].width,
                                              let hoveredDate: Date = proxy.value(atX: xPos) else {
                                            hoveredBucket = nil
                                            return
                                        }
                                        hoveredBucket = snapshot.sparkline60m.min {
                                            abs($0.minuteStart.timeIntervalSince(hoveredDate)) < abs($1.minuteStart.timeIntervalSince(hoveredDate))
                                        }
                                    case .ended:
                                        hoveredBucket = nil
                                    }
                                }
                        }
                    }
                    .frame(height: 68)

                    if nonZeroPoints.isEmpty {
                        Text("近 60 分钟无新 Token 记录")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                    }
                }

                HStack {
                    Text("-60m")
                    Spacer()
                    Text("-30m")
                    Spacer()
                    Text("现在")
                }
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            }

            Divider()
                .opacity(NativeStyle.dividerOpacity(for: colorScheme))

            fiveHourWindowBar
            Text("仅统计本地 Antigravity 日志，不代表订阅剩余额度。")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .nativeGroupContainer(colorScheme: colorScheme)
    }

    private var fiveHourWindowBar: some View {
        let ratio = snapshot.fiveHourUsageRatio
        let clamped = min(1.0, max(0.0, ratio))
        let isOverflow = ratio > 1.0
        let barColor: Color = {
            if ratio >= 1.0 { return NativeStyle.meterCritical }
            if ratio >= 0.80 { return NativeStyle.meterWarning }
            return NativeStyle.meterHealthy(for: colorScheme)
        }()

        let pctText = ratio > 9.99 ? "999%+" : TokenFormatter.percent(ratio)
        let countsText = "\(TokenFormatter.compactCount(snapshot.fiveHourTokens)) / \(TokenFormatter.compactChip(snapshot.fiveHourBudget))"
        let metaText = isOverflow ? "\(pctText) 超额 · \(countsText)" : "\(pctText) · \(countsText)"

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("5h 窗口 · 自设预算")
                    .help("仅统计本地 Antigravity 过去 5 小时的 Token 消耗与自设预算之比")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Spacer(minLength: 6)
                Text(metaText)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(ratio >= 0.80 ? barColor : .primary)
            }

            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(NativeStyle.meterTrack(for: colorScheme))
                        .frame(height: 5)

                    if clamped > 0 {
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(4, width * clamped), height: 5)
                    }

                    // 85% Overdrive threshold notch (1pt × 7pt)
                    Rectangle()
                        .fill(Color.primary.opacity(0.28))
                        .frame(width: 1, height: 7)
                        .offset(x: width * 0.85 - 0.5)
                }
                .frame(height: 7)
            }
            .frame(height: 7)
        }
    }

    // MARK: - [5] Today's Model Breakdown

    private var modelBreakdownSection: some View {
        let allRows = snapshot.todayModelBreakdown
        let visibleRows = isModelsExpanded ? allRows : Array(allRows.prefix(4))
        let hiddenCount = max(0, allRows.count - 4)
        let sevenDayDisplay = appState.config.metricMode == .total
            ? snapshot.sevenDayTotalThroughput
            : snapshot.sevenDayNetUncached

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("今日模型分布")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("7d \(TokenFormatter.compactCount(sevenDayDisplay)) · \(TokenFormatter.currency(snapshot.sevenDayEstimatedCost))")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)

            if allRows.isEmpty {
                Text("今日暂无模型调用记录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 6)
                    .nativeGroupContainer(colorScheme: colorScheme)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if isModelsExpanded {
                            ScrollView {
                                modelRowsStack(visibleRows)
                            }
                            .frame(maxHeight: 170)
                        } else {
                            modelRowsStack(visibleRows)
                        }
                    }

                    if hiddenCount > 0 {
                        Divider()
                            .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                            .padding(.vertical, 5)
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                isModelsExpanded.toggle()
                            }
                        } label: {
                            Text(isModelsExpanded ? "收起 ▴" : "显示其余 \(hiddenCount) 个模型 ▾")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .nativeGroupContainer(colorScheme: colorScheme)
            }
        }
    }

    private func modelRowsStack(_ rows: [ModelBreakdownRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider()
                        .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                        .padding(.vertical, 6)
                }
                modelRowView(row)
            }
        }
    }

    private func modelRowView(_ row: ModelBreakdownRow) -> some View {
        let isSelected = appState.selectedModelKey == row.modelInfo.normalizedKey
        let hasSelection = appState.selectedModelKey != nil
        let barColor = isSelected ? Color.accentColor : NativeStyle.meterHealthy(for: colorScheme)

        return Button {
            appState.toggleModelFilter(row.modelInfo.normalizedKey)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(row.modelInfo.displayName + (row.isEstimatedFallback ? "*" : ""))
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    Text(TokenFormatter.compactCount(row.displayTokens))
                        .font(.system(size: 11, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .frame(width: 44, alignment: .trailing)

                    Text(TokenFormatter.currency(row.estimatedCost))
                        .font(.system(size: 11, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)

                    Text(TokenFormatter.percent(row.share))
                        .font(.system(size: 11, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .frame(width: 30, alignment: .trailing)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(NativeStyle.meterTrack(for: colorScheme))
                        if row.share > 0 {
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(3, geo.size.width * min(1.0, row.share)))
                        }
                    }
                }
                .frame(height: 2)
            }
            .opacity(hasSelection && !isSelected ? 0.40 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("点击仅筛选 60 分钟趋势图；再次点击取消")
    }

    // MARK: - [6] Compact Footer

    private var footerSection: some View {
        VStack(spacing: 4) {
            HStack {
                if appState.demoMode != .off {
                    Text("Demo · \(appState.demoMode.label) (\(TokenFormatter.exactCount(snapshot.demoStepCount)))")
                } else {
                    Text("App \(TokenFormatter.exactCount(snapshot.appStepCount)) · CLI \(TokenFormatter.exactCount(snapshot.cliStepCount))")
                }
                Spacer()
                Text(snapshot.malformedLineCount > 0 ? "忽略 \(snapshot.malformedLineCount) 损坏行" : "本地被动监听")
            }
            .font(.system(size: 10))
            .monospacedDigit()
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 4)
            .help("活跃文件 \(snapshot.activeFileCount) 个")

            HStack(spacing: 10) {
                Menu {
                    ForEach(SourceFilter.allCases) { filter in
                        Button {
                            appState.setSourceFilter(filter)
                        } label: {
                            if appState.effectiveSourceFilter == filter {
                                Label(filter.label, systemImage: "checkmark")
                            } else {
                                Text(filter.label)
                            }
                        }
                    }
                } label: {
                    Text("来源: \(appState.effectiveSourceFilter.label)")
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(appState.demoMode != .off)
                .help("筛选统计来源")

                Menu {
                    ForEach(DemoBoostMode.allCases) { mode in
                        Button {
                            appState.setDemoMode(mode)
                        } label: {
                            if appState.demoMode == mode {
                                Label(mode.menuLabel, systemImage: "checkmark")
                            } else {
                                Text(mode.menuLabel)
                            }
                        }
                    }
                } label: {
                    Text("试烧: \(appState.demoMode.shortLabel)")
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(appState.demoMode == .off ? Color.secondary : Color.orange)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("切换模拟试烧档位")

                Spacer()

                NativeIconButton(systemImage: "power", tooltip: "退出 BurnMeter (⌘Q)") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.horizontal, 4)
            .frame(height: 24)
        }
    }

    // MARK: - Helpers

    private static let minuteFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

// MARK: - Lightweight Plain-Text +Xk Turn Burst

private struct TurnBurstLabel: View {
    let burst: TurnBurst
    let reduceMotion: Bool

    @State private var offsetY: CGFloat = 0
    @State private var opacity: Double = 0

    var body: some View {
        Text("+\(TokenFormatter.compactCount(burst.tokens))")
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(burst.isHeavyTurn ? Color.orange : Color.secondary)
            .offset(x: 4, y: offsetY)
            .opacity(opacity)
            .onAppear { run() }
            .onChange(of: burst.id) { _, _ in run() }
    }

    private func run() {
        if reduceMotion {
            offsetY = -4
            opacity = 1
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(750))
                opacity = 0
            }
            return
        }
        offsetY = 2
        opacity = 0
        withAnimation(.easeOut(duration: 0.16)) {
            offsetY = -6
            opacity = 1
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.easeIn(duration: 0.30)) {
                offsetY = -12
                opacity = 0
            }
        }
    }
}
