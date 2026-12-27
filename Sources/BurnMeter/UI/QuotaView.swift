import SwiftUI

private enum QuotaSourceKind {
    case antigravity
    case codex

    var title: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        }
    }

    var isAG: Bool { self == .antigravity }
}

struct SubscriptionQuotaView: View {
    let store: QuotaStore
    var onOpenSettings: () -> Void = {}
    var onOpenProviderDetail: ((String) -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .vertical) {
            sections
            ScrollView { sections }.frame(maxHeight: 460)
        }
        .onAppear { store.refresh() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                if store.isProviderEnabled(QuotaProviderConfig.codexID) {
                    store.refreshCodex()
                }
            }
        }
    }

    private var sections: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let showAG = store.isProviderEnabled(QuotaProviderConfig.antigravityID)
            let showCodex = store.isProviderEnabled(QuotaProviderConfig.codexID)
            let showDeepSeek = store.isProviderEnabled(QuotaProviderConfig.deepSeekID)
            let enabledCustom = store.customProviders.filter(\.isEnabled)
            let hasAny = showAG || showCodex || showDeepSeek || !enabledCustom.isEmpty

            VStack(alignment: .leading, spacing: NativeStyle.sectionSpacing) {
                if showAG {
                    section(for: .antigravity, now: context.date)
                }
                if showCodex {
                    section(for: .codex, now: context.date)
                }
                if showDeepSeek {
                    DeepSeekBalanceSection(
                        store: store,
                        onOpenSettings: {
                            if let open = onOpenProviderDetail {
                                open(QuotaProviderConfig.deepSeekID)
                            } else {
                                onOpenSettings()
                            }
                        }
                    )
                }
                ForEach(enabledCustom) { custom in
                    CustomBalanceSection(
                        config: custom,
                        store: store,
                        onOpenSettings: {
                            if let open = onOpenProviderDetail {
                                open(custom.id)
                            } else {
                                onOpenSettings()
                            }
                        }
                    )
                }
                if !hasAny {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已停用所有额度来源")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Button("前往设置启用…") {
                            onOpenSettings()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .nativeGroupContainer(colorScheme: colorScheme)
                }
            }
        }
    }

    private func section(for source: QuotaSourceKind, now: Date) -> some View {
        let isAG = source.isAG
        let snapshot = isAG ? store.ag : store.codex
        let failed = isAG ? store.agFailed : store.codexFailed
        let busy = isAG ? store.agBusy : store.codexBusy

        return VStack(alignment: .leading, spacing: 5) {
            // Outer header (Inset Grouped style)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(source.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let plan = snapshot?.plan, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 4)

            // Unified neutral grouped container
            VStack(alignment: .leading, spacing: 4) {
                if let snapshot {
                    if isAG {
                        let groups = ["gemini", "3p"]
                        ForEach(Array(groups.enumerated()), id: \.element) { index, group in
                            if index > 0 {
                                Divider()
                                    .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                                    .padding(.vertical, 4)
                            }
                            let title = group == "gemini" ? "Gemini Models" : "Claude and GPT models"
                            Text(title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.top, index == 0 ? 1 : 0)
                            QuotaRowView(
                                name: "每周",
                                window: snapshot.windows[group + "-weekly"],
                                now: now,
                                source: source.title,
                                group: title,
                                reduceMotion: reduceMotion
                            )
                            QuotaRowView(
                                name: "5小时",
                                window: snapshot.windows[group + "-5h"],
                                now: now,
                                source: source.title,
                                group: title,
                                reduceMotion: reduceMotion
                            )
                        }
                    } else {
                        QuotaRowView(
                            name: "5小时",
                            window: snapshot.windows["300"],
                            now: now,
                            source: source.title,
                            group: "",
                            reduceMotion: reduceMotion
                        )
                        QuotaRowView(
                            name: "每周",
                            window: snapshot.windows["10080"],
                            now: now,
                            source: source.title,
                            group: "",
                            reduceMotion: reduceMotion
                        )

                        Divider()
                            .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                            .padding(.top, 4)
                            .padding(.bottom, 2)

                        HStack {
                            Text("额外额度")
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(snapshot.balance ?? "—")
                                .font(.system(size: 12.5, weight: .regular))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if busy {
                    Text("读取中…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else {
                    HStack {
                        Text("暂未读取到额度")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("重试") {
                            isAG ? store.refresh(force: true) : store.refreshCodex(force: true)
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Outer timestamp
            if let snapshot {
                let timeText = snapshot.updated.formatted(date: .omitted, time: .shortened)
                let labelText = failed ? "上次记录 \(timeText) · 离线" : "更新于 \(timeText)"
                Text(labelText)
                    .font(.system(size: 10.5, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(failed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                    .padding(.horizontal, 4)
                    .help(snapshot.updated.formatted(date: .complete, time: .standard))
            }
        }
    }
}

private struct QuotaRowView: View {
    let name: String
    let window: QuotaWindow?
    let now: Date
    let source: String
    let group: String
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let label = window?.label(at: now) ?? "—"
        let reset = window?.reset
        let absolute = reset?.formatted(date: .complete, time: .standard) ?? ""
        let remaining = window?.remaining
        let isExpired = label == "待更新"
        let isUnknown = isExpired || remaining == nil
        let isExhausted = !isUnknown && remaining == 0
        let isWarning = !isUnknown && (remaining ?? 100) > 0 && (remaining ?? 100) < 20
        let fraction: Double = isUnknown ? 0 : min(1, max(0, (remaining ?? 0) / 100))

        let valueColor: Color = {
            if isExhausted { return NativeStyle.meterCritical }
            if isWarning { return NativeStyle.meterWarning }
            if isUnknown { return .secondary }
            return .primary
        }()

        let trackColor = NativeStyle.meterTrack(for: colorScheme)
        let barFillColor = isWarning ? NativeStyle.meterWarning : NativeStyle.meterHealthy(for: colorScheme)

        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Text(name)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 64, alignment: .leading)

                Group {
                    if let reset, reset > now {
                        let mins = Int(ceil(reset.timeIntervalSince(now) / 60))
                        Text(mins >= 1440 ? "\(mins / 1440)天\(mins % 1440 / 60)小时" : "\(mins / 60)小时\(mins % 60)分")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("")
                    }
                }
                .font(.system(size: 11, weight: .regular))
                .monospacedDigit()
                .frame(width: 136, alignment: .leading)
                .lineLimit(1)

                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(valueColor)
                    .frame(width: 88, alignment: .trailing)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(trackColor)
                    if !isUnknown, fraction > 0 {
                        Capsule()
                            .fill(barFillColor)
                            .frame(width: max(4, geo.size.width * fraction))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
                    }
                }
            }
            .frame(height: 4)
        }
        .frame(minHeight: 28)
        .help(absolute)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([source, group, name, "剩余 " + label, absolute].filter { !$0.isEmpty }.joined(separator: "，"))
    }
}

private struct DeepSeekBalanceSection: View {
    let store: QuotaStore
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let snapshot = store.deepSeek
        let error = store.deepSeekError
        let keySource = store.deepSeekKeySource
        let model = store.deepSeekEstimateModel
        let period = store.deepSeekEstimatePeriod

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("DeepSeek")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text("API")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 4) {
                if keySource == .none {
                    HStack {
                        Text("未配置 API Key")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("设置 API Key…") {
                            onOpenSettings()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                } else if error == .invalidKey {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("密钥无效")
                                .font(.system(size: 12))
                                .foregroundStyle(NativeStyle.meterWarning)
                            Spacer()
                            Button("检查 Key") {
                                onOpenSettings()
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .buttonStyle(.plain)
                        }
                        Text("请在设置中更新 DeepSeek API Key")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                } else if let snapshot, !snapshot.displayBalances.isEmpty {
                    let displayList = snapshot.displayBalances
                    if displayList.count == 1, let balance = displayList.first {
                        singleCurrencyContent(
                            snapshot: snapshot,
                            balance: balance,
                            model: model,
                            period: period
                        )
                    } else {
                        multiCurrencyContent(
                            snapshot: snapshot,
                            balances: displayList,
                            model: model,
                            period: period
                        )
                    }
                } else if store.deepSeekBusy {
                    Text("读取中…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else if let error {
                    noSnapshotErrorView(error: error)
                } else {
                    Text("读取中…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilitySummary(snapshot: snapshot, keySource: keySource, model: model, period: period, error: error))

            if let snapshot, error != .invalidKey {
                let timeText = snapshot.updated.formatted(date: .omitted, time: .shortened)
                let labelText: String = {
                    if let error {
                        return "上次记录 \(timeText) · \(error.staleTimestampTag)"
                    }
                    return "更新于 \(timeText)"
                }()
                let helpText: String = {
                    let full = snapshot.updated.formatted(date: .complete, time: .standard)
                    if let error {
                        return "\(full)（\(error.userMessage)）"
                    }
                    return full
                }()
                Text(labelText)
                    .font(.system(size: 10.5, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(error != nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                    .padding(.horizontal, 4)
                    .help(helpText)
            }
        }
    }

    @ViewBuilder
    private func singleCurrencyContent(
        snapshot: DeepSeekBalanceSnapshot,
        balance: DeepSeekCurrencyBalance,
        model: DeepSeekEstimateModel,
        period: DeepSeekEstimatePeriod
    ) -> some View {
        let balanceColor: Color = {
            if balance.isDepleted { return NativeStyle.meterCritical }
            if balance.isLow { return NativeStyle.meterWarning }
            return .primary
        }()

        HStack(alignment: .firstTextBaseline) {
            Text("可用余额")
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(.primary)
            Spacer()
            Text(balance.formattedTotal)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(balanceColor)
        }

        if balance.isDepleted {
            Text(balance.isNegative ? "余额不足 · 约合 0 tokens" : "余额用尽 · 约合 0 tokens")
                .font(.system(size: 11, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else {
            if balance.granted > 0 {
                Text("充值 \(balance.formattedToppedUp) · 赠送 \(balance.formattedGranted)")
                    .font(.system(size: 11, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("优先消耗赠金")
            }

            Divider()
                .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                .padding(.top, 4)
                .padding(.bottom, 2)

            let estimateText = balance.formattedEstimatedTokens(for: model, period: period, at: snapshot.updated) ?? "—"
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("约合可用")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(estimateText)
                        .font(.system(size: 11.5, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                if model.officialRates(currency: balance.currency, isPeak: period.resolvedIsPeak(at: snapshot.updated)) != nil {
                    Text(model.shortCaption(period: period, at: snapshot.updated))
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                } else {
                    Text("无 \(balance.currency.uppercased()) 官方单价")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .help(model.assumptionSummary(currency: balance.currency, balance: balance.total, period: period, at: snapshot.updated))

            if !snapshot.isAvailable {
                Text("账户暂不可用")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(NativeStyle.meterWarning)
                    .padding(.top, 1)
            }
        }
    }

    @ViewBuilder
    private func multiCurrencyContent(
        snapshot: DeepSeekBalanceSnapshot,
        balances: [DeepSeekCurrencyBalance],
        model: DeepSeekEstimateModel,
        period: DeepSeekEstimatePeriod
    ) -> some View {
        ForEach(Array(balances.enumerated()), id: \.element.currency) { index, balance in
            if index > 0 {
                Divider()
                    .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                    .padding(.vertical, 3)
            }
            let balanceColor: Color = {
                if balance.isDepleted { return NativeStyle.meterCritical }
                if balance.isLow { return NativeStyle.meterWarning }
                return .primary
            }()

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(balance.currency.uppercased()) 余额")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(balance.formattedTotal)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(balanceColor)
                }

                let parts: [String] = {
                    var items = ["充值 \(balance.formattedToppedUp)"]
                    if balance.granted > 0 {
                        items.append("赠送 \(balance.formattedGranted)")
                    }
                    let estimate = balance.formattedEstimatedTokens(for: model, period: period, at: snapshot.updated) ?? "—"
                    items.append(estimate)
                    return items
                }()

                Text(parts.joined(separator: " · "))
                    .font(.system(size: 11, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help(model.assumptionSummary(currency: balance.currency, balance: balance.total, period: period, at: snapshot.updated))
        }

        Text(model.shortCaption(period: period, at: snapshot.updated))
            .font(.system(size: 10, weight: .regular))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.top, 2)

        if !snapshot.isAvailable {
            Text("账户暂不可用")
                .font(.system(size: 10.5, weight: .regular))
                .foregroundStyle(NativeStyle.meterWarning)
        }
    }

    @ViewBuilder
    private func noSnapshotErrorView(error: DeepSeekFetchError) -> some View {
        switch error {
        case .insufficientBalance:
            HStack(alignment: .firstTextBaseline) {
                Text("余额不足")
                    .font(.system(size: 12))
                    .foregroundStyle(NativeStyle.meterCritical)
                Spacer()
                Text("0 tokens")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        case .invalidResponse:
            HStack(alignment: .firstTextBaseline) {
                Text("可用余额")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                Spacer()
                Text("—")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text("数据异常")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        default:
            HStack {
                Text(error.userMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("重试") {
                    store.refreshDeepSeek(force: true)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .buttonStyle(.plain)
            }
            .padding(.vertical, 2)
        }
    }

    private func accessibilitySummary(
        snapshot: DeepSeekBalanceSnapshot?,
        keySource: DeepSeekKeySource,
        model: DeepSeekEstimateModel,
        period: DeepSeekEstimatePeriod,
        error: DeepSeekFetchError?
    ) -> String {
        if keySource == .none {
            return "DeepSeek，未配置 API Key，按钮：设置 API Key"
        }
        if error == .invalidKey {
            return "DeepSeek，密钥无效，请在设置中更新，按钮：检查 Key"
        }
        guard let snapshot, !snapshot.displayBalances.isEmpty else {
            return error.map { "DeepSeek，\($0.userMessage)" } ?? "DeepSeek，读取中"
        }
        var parts = ["DeepSeek"]
        for balance in snapshot.displayBalances {
            let label = snapshot.hasMultipleDisplayCurrencies ? "\(balance.currency.uppercased()) 余额" : "可用余额"
            parts.append("\(label) \(balance.formattedTotal)")
            if balance.granted > 0 {
                parts.append("充值 \(balance.formattedToppedUp)")
                parts.append("赠送 \(balance.formattedGranted)")
            }
            if let estimate = balance.formattedEstimatedTokens(for: model, period: period, at: snapshot.updated) {
                parts.append("约合可用 \(estimate)")
            }
        }
        let periodLabel = period.resolvedIsPeak(at: snapshot.updated) ? "高峰时段" : "空闲时段"
        parts.append("按 \(model.displayName) \(periodLabel) 8比2 读写 50% 缓存估算")
        if !snapshot.isAvailable {
            parts.append("账户暂不可用")
        }
        let timeText = snapshot.updated.formatted(date: .omitted, time: .shortened)
        if let error {
            parts.append("\(error.userMessage)，显示上次记录 \(timeText)")
        } else {
            parts.append("更新于 \(timeText)")
        }
        return parts.joined(separator: "，")
    }
}

private struct CustomBalanceSection: View {
    let config: QuotaProviderConfig
    let store: QuotaStore
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let snapshot = store.customSnapshots[config.id]
        let error = store.customErrors[config.id]
        let isBusy = store.customBusy.contains(config.id)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(config.name.isEmpty ? "自定义接口" : config.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("API")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 4) {
                if error == .invalidKey {
                    HStack {
                        Text("密钥无效")
                            .font(.system(size: 12))
                            .foregroundStyle(NativeStyle.meterWarning)
                        Spacer()
                        Button("检查设置") {
                            onOpenSettings()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                } else if let snapshot {
                    let balanceColor: Color = {
                        if snapshot.isDepleted { return NativeStyle.meterCritical }
                        if snapshot.isLow { return NativeStyle.meterWarning }
                        return .primary
                    }()

                    HStack(alignment: .firstTextBaseline) {
                        Text("可用余额")
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(snapshot.formattedValue)
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(balanceColor)
                    }
                } else if isBusy {
                    Text("读取中…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else if let error {
                    HStack {
                        Text(error.userMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("重试") {
                            store.refreshCustom(providerID: config.id, force: true)
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                } else {
                    Text("读取中…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            if let snapshot, error != .invalidKey {
                let timeText = snapshot.updated.formatted(date: .omitted, time: .shortened)
                let labelText: String = {
                    if let error {
                        return "上次记录 \(timeText) · \(error.staleTimestampTag)"
                    }
                    return "更新于 \(timeText)"
                }()
                Text(labelText)
                    .font(.system(size: 10.5, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(error != nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                    .padding(.horizontal, 4)
            }
        }
    }
}
