import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var deepSeekKeyDraft = ""
    @State private var deepSeekKeyMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: NativeStyle.sectionSpacing) {
                        displayAndNotificationsSection
                        metricAndThresholdsSection
                        sourcesAndPricingSection
                        deepSeekSection
                            .id("deepseek-settings")
                    }
                }
                .frame(maxHeight: 470)
                .onAppear {
                    if appState.focusDeepSeekSettings {
                        let action = { proxy.scrollTo("deepseek-settings", anchor: .bottom) }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            if reduceMotion {
                                action()
                            } else {
                                withAnimation(.easeOut(duration: 0.2), action)
                            }
                            appState.focusDeepSeekSettings = false
                        }
                    }
                }
            }
        }
        .padding(.horizontal, NativeStyle.outerPaddingH)
        .padding(.vertical, NativeStyle.outerPaddingV)
        .frame(width: 340)
    }

    // MARK: - Header

    private var header: some View {
        ZStack {
            Text("设置")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            HStack {
                Button {
                    appState.navigateTo(.dashboard)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .medium))
                        Text("返回")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",", modifiers: .command)
                Spacer()
            }
        }
        .frame(height: 26)
    }

    // MARK: - Section 1: General & Display

    private var displayAndNotificationsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("通用与显示")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 8) {
                Picker(
                    "",
                    selection: Binding(
                        get: { appState.config.displayMode },
                        set: { mode in appState.updateConfig { $0.displayMode = mode } }
                    )
                ) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.localizedLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                HStack {
                    Text("预览")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 4) {
                        Image(nsImage: appState.flameAnimator.currentFrame)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 14, height: 14)
                            .offset(y: -0.5)
                        if let text = appState.menuBarText {
                            Text(text)
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(appState.snapshot.isIdle ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                // Launch at Login (SMAppService.mainApp)
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(
                        "开机自动启动",
                        isOn: Binding(
                            get: { appState.launchAtLogin.status.isOn },
                            set: { enabled in appState.launchAtLogin.setEnabled(enabled) }
                        )
                    )
                    .font(.system(size: 12.5))
                    .controlSize(.small)
                    .disabled(!appState.launchAtLogin.isRunningFromAppBundle)

                    if let hint = appState.launchAtLogin.status.hint {
                        HStack(spacing: 6) {
                            Text(hint)
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                            if appState.launchAtLogin.status == .requiresApproval {
                                Spacer()
                                Button("打开登录项设置") {
                                    appState.launchAtLogin.openSystemSettingsLoginItems()
                                }
                                .font(.system(size: 10, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                // Overload Notifications (UserNotifications)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(
                        "5h 预算越线通知 (85% / 100%)",
                        isOn: Binding(
                            get: { appState.config.overloadNotificationsEnabled },
                            set: { enabled in
                                appState.updateConfig { $0.overloadNotificationsEnabled = enabled }
                                if enabled {
                                    Task { _ = await appState.overloadNotifier.enableAndAuthorize() }
                                }
                            }
                        )
                    )
                    .font(.system(size: 12.5))
                    .controlSize(.small)

                    if appState.config.overloadNotificationsEnabled {
                        Toggle(
                            "持续高燃速通知 (> Boost 60s)",
                            isOn: Binding(
                                get: { appState.config.overloadNotifyOnRate },
                                set: { val in appState.updateConfig { $0.overloadNotifyOnRate = val } }
                            )
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .controlSize(.small)

                        HStack(spacing: 6) {
                            if appState.overloadNotifier.authStatus == .denied {
                                Text("系统通知权限已拒绝")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.orange)
                                Button("前往设置") {
                                    appState.overloadNotifier.openSystemNotificationSettings()
                                }
                                .font(.system(size: 10, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            } else if appState.overloadNotifier.authStatus == .unsupported {
                                Text("需从 BurnMeter.app 启动后发送")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            } else if let status = appState.overloadNotifier.lastStatusMessage {
                                Text(status)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button("发送测试通知") {
                                Task { await appState.overloadNotifier.sendTestNotification() }
                            }
                            .font(.system(size: 10, weight: .medium))
                            .controlSize(.mini)
                            .buttonStyle(.bordered)
                            .disabled(!appState.overloadNotifier.isSupported)
                        }
                    }
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)
        }
    }

    // MARK: - Section 2: Metric & Thresholds

    private var metricAndThresholdsSection: some View {
        let mode = appState.config.metricMode
        let chips = ThresholdPreset.quickBudgetChips(for: mode)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("口径与阈值")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("重置当前预设") {
                    appState.updateConfig {
                        $0.activePreset = ThresholdPreset.defaultPreset(for: $0.metricMode)
                    }
                }
                .font(.system(size: 10.5))
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 8) {
                Picker(
                    "",
                    selection: Binding(
                        get: { appState.config.metricMode },
                        set: { next in appState.updateConfig { $0.metricMode = next } }
                    )
                ) {
                    ForEach(MetricMode.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("5h 预算")
                            .font(.system(size: 12))
                        Spacer()
                        numberField(
                            value: Binding(
                                get: { appState.config.fiveHourTokenBudget },
                                set: { val in
                                    let clamped = max(100_000, min(500_000_000, val))
                                    appState.updateConfig { $0.fiveHourTokenBudget = clamped }
                                }
                            ),
                            width: 104
                        )
                    }

                    HStack(spacing: 5) {
                        Text("快捷预设")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        Spacer()
                        ForEach(chips, id: \.self) { chip in
                            let isSelected = appState.config.fiveHourTokenBudget == chip
                            Button(TokenFormatter.compactChip(chip)) {
                                appState.updateConfig { $0.fiveHourTokenBudget = chip }
                            }
                            .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                            .monospacedDigit()
                            .controlSize(.mini)
                            .buttonStyle(.bordered)
                            .tint(isSelected ? .accentColor : .secondary)
                        }
                    }
                }

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                HStack(spacing: 8) {
                    labeledCompactField(
                        title: "Cruise 上限",
                        value: Binding(
                            get: { Int(appState.config.cruiseMaxTokPerMin.rounded()) },
                            set: { val in
                                let clamped = max(500, val)
                                appState.updateConfig {
                                    $0.cruiseMaxTokPerMin = Double(clamped)
                                    if $0.boostMaxTokPerMin <= $0.cruiseMaxTokPerMin {
                                        $0.boostMaxTokPerMin = $0.cruiseMaxTokPerMin + 1_000
                                    }
                                }
                            }
                        )
                    )
                    labeledCompactField(
                        title: "Boost 上限",
                        value: Binding(
                            get: { Int(appState.config.boostMaxTokPerMin.rounded()) },
                            set: { val in
                                let clamped = max(Int(appState.config.cruiseMaxTokPerMin) + 1_000, val)
                                appState.updateConfig { $0.boostMaxTokPerMin = Double(clamped) }
                            }
                        )
                    )
                    labeledCompactField(
                        title: "Heavy Turn",
                        value: Binding(
                            get: { appState.config.heavyTurnTokens },
                            set: { val in
                                let clamped = max(1_000, val)
                                appState.updateConfig { $0.heavyTurnTokens = clamped }
                            }
                        )
                    )
                }

                Text(
                    mode == .net
                        ? "净新增仅计 input + output，两套口径阈值独立持久化。"
                        : "总吞吐计入 input + cache_read + output，与净新增互不串档。"
                )
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            }
            .nativeGroupContainer(colorScheme: colorScheme)
        }
    }

    private func labeledCompactField(title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            numberField(value: value, width: nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func numberField(value: Binding<Int>, width: CGFloat?) -> some View {
        TextField("", value: value, format: .number)
            .font(.system(size: 11).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(width: width)
    }

    // MARK: - Section 3: Sources & Pricing

    private var sourcesAndPricingSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("数据源与定价")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Toggle(
                        "App 日志",
                        isOn: Binding(
                            get: { appState.config.watchAppLogs },
                            set: { val in appState.updateConfig { $0.watchAppLogs = val } }
                        )
                    )
                    .font(.system(size: 12))
                    .controlSize(.small)

                    Toggle(
                        "CLI 日志",
                        isOn: Binding(
                            get: { appState.config.watchCLILogs },
                            set: { val in appState.updateConfig { $0.watchCLILogs = val } }
                        )
                    )
                    .font(.system(size: 12))
                    .controlSize(.small)
                    Spacer()
                }

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                HStack(spacing: 6) {
                    Button("编辑模型定价…") {
                        appState.navigateTo(.pricingEditor)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)

                    Button("打开 pricing.json") {
                        appState.openOrCreatePricingOverride()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)

                    Spacer()

                    NativeIconButton(systemImage: "arrow.clockwise", tooltip: "重新加载 pricing.json") {
                        appState.reloadPricing()
                    }
                }

                if let status = appState.pricingStatusMessage {
                    Text(status)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                if let warning = appState.pricingCatalog.validationWarnings.first {
                    Text(warning)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.orange)
                        .lineLimit(2)
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)
        }
    }

    // MARK: - Section 4: DeepSeek Balance

    private var deepSeekSection: some View {
        let store = appState.quotas
        let keySource = store.deepSeekKeySource
        let isInvalidKey = store.deepSeekError == .invalidKey && keySource != .none
        let statusText = isInvalidKey ? "已保存 · 密钥无效" : keySource.statusText

        return VStack(alignment: .leading, spacing: 5) {
            Text("DeepSeek 余额")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("凭证状态")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundStyle(isInvalidKey ? NativeStyle.meterWarning : .secondary)
                }

                HStack(spacing: 6) {
                    SecureField("sk-...", text: $deepSeekKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11))

                    Button("保存") {
                        let ok = store.saveDeepSeekKey(deepSeekKeyDraft)
                        if ok {
                            deepSeekKeyDraft = ""
                            deepSeekKeyMessage = "已保存至钥匙串并开始查询"
                        } else {
                            deepSeekKeyMessage = "保存失败，请检查输入"
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(deepSeekKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if keySource == .keychain {
                    HStack {
                        Spacer()
                        Button("清除钥匙串中的 Key") {
                            let fallbackSource = store.clearDeepSeekKey()
                            if fallbackSource == .environment {
                                deepSeekKeyMessage = "已清除钥匙串 Key，当前回退至环境变量"
                            } else {
                                deepSeekKeyMessage = "已清除钥匙串 Key"
                            }
                        }
                        .font(.system(size: 10.5))
                        .foregroundStyle(NativeStyle.meterCritical)
                        .buttonStyle(.plain)
                    }
                } else if keySource == .environment {
                    Text("留空时自动使用环境变量 DEEPSEEK_API_KEY。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                if let msg = deepSeekKeyMessage {
                    Text(msg)
                        .font(.system(size: 10))
                        .foregroundStyle(msg.contains("失败") ? NativeStyle.meterCritical : .secondary)
                }

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                HStack {
                    Text("参考折算模型")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                    Picker(
                        "参考折算模型",
                        selection: Binding(
                            get: { store.deepSeekEstimateModel },
                            set: { store.deepSeekEstimateModel = $0 }
                        )
                    ) {
                        ForEach(DeepSeekEstimateModel.allCases) { model in
                            Text(model.displayName).tag(model)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 152)
                }
                .help(store.deepSeekEstimateModel.assumptionSummary(
                    currency: store.deepSeek?.primaryBalance?.currency ?? "CNY",
                    period: store.deepSeekEstimatePeriod
                ))

                HStack {
                    Text("估算时段")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                    Picker(
                        "估算时段",
                        selection: Binding(
                            get: { store.deepSeekEstimatePeriod },
                            set: { store.deepSeekEstimatePeriod = $0 }
                        )
                    ) {
                        ForEach(DeepSeekEstimatePeriod.allCases) { period in
                            Text(period.label).tag(period)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 152)
                }

                Text("密钥仅存入 macOS 钥匙串；仅打开弹窗或手动刷新时按需查询。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .nativeGroupContainer(colorScheme: colorScheme)
        }
    }
}
