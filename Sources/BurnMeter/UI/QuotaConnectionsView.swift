import SwiftUI

/// Secondary detail page for configuring built-in CLI/API providers and custom HTTP JSON balance endpoints.
/// Strictly follows M11_PROVIDER_ENDPOINTS_SPEC.md and M6 NativeStyle Inset Grouped visual tokens.
struct QuotaConnectionsView: View {
    @Bindable var appState: AppState
    let providerID: String?
    let isNewCustom: Bool

    @Environment(\.colorScheme) private var colorScheme

    @State private var draftConfig: QuotaProviderConfig
    @State private var keyDraft = ""
    @State private var keyStatusMessage: String?
    @State private var testResult: ProviderTestResult?
    @State private var isTesting = false
    @State private var divisorText: String
    @State private var saveErrorMessage: String?
    @State private var didInitialize = false

    init(appState: AppState, providerID: String?, isNewCustom: Bool) {
        self.appState = appState
        self.providerID = providerID
        self.isNewCustom = isNewCustom
        let resolved: QuotaProviderConfig = {
            if isNewCustom || providerID == nil {
                return QuotaProviderConfig.makeCustom()
            }
            if let id = providerID, let found = appState.quotas.provider(id: id) {
                return found
            }
            return QuotaProviderConfig.defaultDeepSeek
        }()
        self._draftConfig = State(initialValue: resolved)
        self._divisorText = State(initialValue: Self.formatDivisor(resolved.divisor))
    }

    @State private var confirmedDestination = false
    @State private var testGeneration = 0

    private var endpointChanged: Bool {
        guard let saved = appState.quotas.provider(id: draftConfig.id) else { return false }
        return saved.effectiveEndpointURLString != draftConfig.effectiveEndpointURLString
    }

    // Invalidate confirmation before the edited URL can be used by a request.
    private var endpointBinding: Binding<String> {
        Binding(get: { draftConfig.endpointURL }, set: { value in
            guard value != draftConfig.endpointURL else { return }
            confirmedDestination = false
            keyDraft = ""
            invalidateFeedback()
            draftConfig.endpointURL = value
        })
    }

    private var hasDraftKey: Bool {
        !keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func invalidateFeedback() {
        testGeneration += 1
        testResult = nil
        keyStatusMessage = nil
        saveErrorMessage = nil
    }

    @ViewBuilder private var destinationNotice: some View {
        if endpointChanged, case .valid(let url) = ProviderEndpointValidator.validate(draftConfig.effectiveEndpointURLString) {
            VStack(alignment: .leading, spacing: 4) {
                Text(draftConfig.kind == .deepSeekAPI ? "地址已更改。请确认新地址并重新输入密钥。" : "请确认新地址。需要鉴权时请重新输入密钥。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                let port = url.port.map { ":\($0)" } ?? ""
                let destination = (url.scheme ?? "") + "://" + (url.host ?? "") + port
                Toggle("确认使用 " + destination, isOn: $confirmedDestination)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var headerTitle: String {
        if isNewCustom {
            return "添加自定义接口"
        }
        let trimmed = draftConfig.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "自定义接口" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: NativeStyle.sectionSpacing) {
                    switch draftConfig.kind {
                    case .antigravityCLI, .codexCLI:
                        cliDetailSections
                    case .deepSeekAPI:
                        deepSeekDetailSections
                    case .customJSONAPI:
                        customAPIDetailSections
                    }
                }
            }
            .frame(maxHeight: 470)
        }
        .padding(.horizontal, NativeStyle.outerPaddingH)
        .padding(.vertical, NativeStyle.outerPaddingV)
        .frame(width: 340)
        .onChange(of: keyDraft) { _, newValue in
            if !newValue.isEmpty { invalidateFeedback() }
            else { testGeneration += 1; testResult = nil }
        }
        .onChange(of: draftConfig) { _, _ in
            testGeneration += 1
            testResult = nil
        }
        .onChange(of: divisorText) { _, _ in invalidateFeedback() }
        .onAppear {
            guard !didInitialize else { return }
            didInitialize = true
            if !isNewCustom, let id = providerID, let current = appState.quotas.provider(id: id) {
                draftConfig = current
                divisorText = Self.formatDivisor(current.divisor)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        ZStack {
            Text(headerTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 56)

            HStack {
                Button {
                    appState.navigateTo(.settings)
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
                Spacer()
            }
        }
        .frame(height: 26)
    }

    // MARK: - 3.1 Local / CLI (Antigravity, Codex)

    private var cliDetailSections: some View {
        let isCodex = draftConfig.kind == .codexCLI
        let resolvedBinaryPath: String? = {
            if isCodex {
                return CodexQuotaReader.resolveCodexBinary(overridePath: draftConfig.trimmedCLIPath)?.path
            }
            return AGQuotaReader.resolveAGBinary(overridePath: draftConfig.trimmedCLIPath)?.path
        }()
        let hasCustomPath = draftConfig.trimmedCLIPath != nil
        let hasCustomSessions = isCodex && draftConfig.trimmedSessionsDir != nil

        return VStack(alignment: .leading, spacing: NativeStyle.sectionSpacing) {
            // Container 1: Enable & Status
            VStack(alignment: .leading, spacing: 8) {
                Toggle(
                    "在剩余额度页显示",
                    isOn: Binding(
                        get: { draftConfig.isEnabled },
                        set: { enabled in
                            draftConfig.isEnabled = enabled
                            appState.quotas.updateProvider(draftConfig)
                        }
                    )
                )
                .font(.system(size: 12.5))
                .controlSize(.small)

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                HStack {
                    Text("当前来源")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(hasCustomPath ? "自定义路径" : "自动探测")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("探测路径")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text(resolvedBinaryPath ?? "未检测到可执行文件")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(resolvedBinaryPath == nil ? AnyShapeStyle(NativeStyle.meterWarning) : AnyShapeStyle(.tertiary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Container 2: Paths & Diagnostics
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("自定义可执行路径")
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                        Spacer()
                        if hasCustomPath {
                            Button("恢复默认") {
                                draftConfig.cliPath = ""
                                appState.quotas.updateProvider(draftConfig)
                                testResult = nil
                            }
                            .font(.system(size: 10.5))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }

                    if !isCodex {
                        Text("选择 agy 命令行程序，勿选 Antigravity.app。留空可自动探测。")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    TextField("留空自动探测", text: $draftConfig.cliPath)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11, design: .monospaced))
                        .onChange(of: draftConfig.cliPath) { _, _ in
                            appState.quotas.updateProvider(draftConfig)
                        }
                }

                if isCodex {
                    Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("会话日志目录")
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)
                            Spacer()
                            if hasCustomSessions {
                                Button("恢复默认") {
                                    draftConfig.sessionsDir = ""
                                    appState.quotas.updateProvider(draftConfig)
                                    testResult = nil
                                }
                                .font(.system(size: 10.5))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }

                        TextField("留空默认 ~/.codex/sessions", text: $draftConfig.sessionsDir)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .font(.system(size: 11, design: .monospaced))
                            .onChange(of: draftConfig.sessionsDir) { _, _ in
                                appState.quotas.updateProvider(draftConfig)
                            }
                    }
                }

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                HStack(spacing: 8) {
                    Button(isTesting ? "读取中…" : "测试读取") {
                        runCLITest()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .disabled(isTesting)

                    Spacer(minLength: 4)

                    if let testResult {
                        Text(testResult.message)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(testResult.isSuccess ? Color.secondary : NativeStyle.meterWarning)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)
        }
    }

    // MARK: - 3.2 Built-in API (DeepSeek)

    private var deepSeekDetailSections: some View {
        let store = appState.quotas
        let keySource: DeepSeekKeySource = endpointChanged ? .none : store.deepSeekKeySource
        let isInvalidKey = store.deepSeekError == .invalidKey && keySource != .none
        let statusText: String = {
            if isInvalidKey { return "密钥无效" }
            switch keySource {
            case .keychain: return "钥匙串已配置"
            case .environment: return "环境变量"
            case .none: return "未配置"
            }
        }()
        let urlValidation = ProviderEndpointValidator.validate(draftConfig.effectiveEndpointURLString)
        let isURLCustomized = draftConfig.isDeepSeekURLCustomized

        return VStack(alignment: .leading, spacing: NativeStyle.sectionSpacing) {
            // Container 1: Enable & Endpoint URL
            VStack(alignment: .leading, spacing: 8) {
                Toggle(
                    "在剩余额度页显示",
                    isOn: Binding(
                        get: { draftConfig.isEnabled },
                        set: { enabled in
                            draftConfig.isEnabled = enabled
                            if var saved = store.provider(id: draftConfig.id) {
                                saved.isEnabled = enabled
                                store.updateProvider(saved)
                            }
                        }
                    )
                )
                .font(.system(size: 12.5))
                .controlSize(.small)

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("接口地址")
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                        Spacer()
                        if isURLCustomized {
                            Button("恢复官方地址") {
                                endpointBinding.wrappedValue = QuotaProviderConfig.defaultDeepSeekEndpoint
                                testResult = nil
                            }
                            .font(.system(size: 10.5))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }

                    TextField(QuotaProviderConfig.defaultDeepSeekEndpoint, text: endpointBinding)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11, design: .monospaced))
                    destinationNotice
                    if let error = urlValidation.errorMessage {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(NativeStyle.meterCritical)
                    }
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Container 2: Keychain Credentials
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
                    SecureField("sk-...", text: $keyDraft)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11))

                    Button("保存") {
                        guard urlValidation.isValid else { return }
                        if store.saveDeepSeekProvider(draftConfig, apiKeyDraft: keyDraft) {
                            keyDraft = ""
                            keyStatusMessage = "已保存"
                            testResult = nil
                            testGeneration += 1
                        } else {
                            keyStatusMessage = "保存失败，请检查地址和钥匙串权限后重试。"
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasDraftKey || !urlValidation.isValid || (endpointChanged && !confirmedDestination) || isTesting)
                }

                if keySource == .keychain {
                    HStack {
                        Spacer()
                        Button("清除钥匙串中的 Key") {
                            guard store.clearProviderKey(providerID: draftConfig.id) else {
                                keyStatusMessage = "清除失败，请检查钥匙串权限后重试。"
                                return
                            }
                            keyDraft = ""
                            testGeneration += 1
                            let fallback = store.deepSeekKeySource
                            keyStatusMessage = fallback == .environment
                                ? "已清除钥匙串 Key，当前回退至环境变量"
                                : "已清除钥匙串 Key"
                            testResult = nil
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

                if let msg = keyStatusMessage {
                    Text(msg)
                        .font(.system(size: 10))
                        .foregroundStyle(msg.contains("失败") ? NativeStyle.meterCritical : .secondary)
                }

                Text("密钥按渠道独立存入 macOS 钥匙串，不写入配置文件或日志。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Container 3: DeepSeek Estimate Settings (migrated intact from SettingsView)
            VStack(alignment: .leading, spacing: 8) {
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

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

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
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Bottom test row
            HStack(spacing: 8) {
                Button(isTesting ? "测试中…" : "测试连接") {
                    runDeepSeekTest()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .disabled(isTesting || !urlValidation.isValid || (endpointChanged && (!confirmedDestination || !hasDraftKey)))

                Spacer(minLength: 4)

                if let testResult {
                    Text(testResult.message)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(testResult.isSuccess ? Color.secondary : NativeStyle.meterWarning)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - 3.3 Custom JSON API

    private var customAPIDetailSections: some View {
        let store = appState.quotas
        let keySource: DeepSeekKeySource = endpointChanged ? .none : store.providerKeySource(for: draftConfig.id)
        let urlValidation = ProviderEndpointValidator.validate(draftConfig.endpointURL)
        let parsedDivisor = Double(divisorText.trimmingCharacters(in: .whitespacesAndNewlines))
        let isDivisorValid = parsedDivisor.map { $0.isFinite && $0 > 0 } ?? false
        let isNameValid = !draftConfig.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isKeyPathValid = !draftConfig.jsonKeyPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let canSave = isNameValid && urlValidation.isValid && isKeyPathValid && isDivisorValid

        return VStack(alignment: .leading, spacing: NativeStyle.sectionSpacing) {
            // Container 1: Basic Info & URL
            VStack(alignment: .leading, spacing: 8) {
                if !isNewCustom {
                    Toggle(
                        "在剩余额度页显示",
                        isOn: $draftConfig.isEnabled
                    )
                    .font(.system(size: 12.5))
                    .controlSize(.small)

                    Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("名称")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    TextField("例如 OpenRouter", text: $draftConfig.name)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11.5))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("余额接口 URL (GET)")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    TextField("https://example.com/api/balance", text: endpointBinding)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11, design: .monospaced))

                    destinationNotice
                    if !draftConfig.endpointURL.isEmpty, let error = urlValidation.errorMessage {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(NativeStyle.meterCritical)
                    }
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Container 2: Keychain Auth Key
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("鉴权 Key")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(keySource == .keychain ? "钥匙串已配置" : "可选（无鉴权留空）")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                SecureField("Bearer Token（可留空）", text: $keyDraft)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(size: 11))

                if keySource == .keychain && !isNewCustom {
                    HStack {
                        Spacer()
                        Button("清除钥匙串中的 Key") {
                            guard store.clearProviderKey(providerID: draftConfig.id) else {
                                keyStatusMessage = "清除失败，请检查钥匙串权限后重试。"
                                return
                            }
                            keyDraft = ""
                            testGeneration += 1
                            testResult = nil
                            keyStatusMessage = "已清除钥匙串 Key"
                        }
                        .font(.system(size: 10.5))
                        .foregroundStyle(NativeStyle.meterCritical)
                        .buttonStyle(.plain)
                    }
                }

                if let keyStatusMessage {
                    Text(keyStatusMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(keyStatusMessage.contains("失败") ? NativeStyle.meterCritical : .secondary)
                }

                Text("密钥仅存入 macOS 钥匙串，请勿写入接口地址。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Container 3: Response Mapping (minimal 3 items)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("余额字段路径")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    TextField("例如 total_balance 或 data.remaining", text: $draftConfig.jsonKeyPath)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11, design: .monospaced))
                }

                Divider().opacity(NativeStyle.dividerOpacity(for: colorScheme))

                HStack {
                    Text("币种 / 单位")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                    Picker("币种 / 单位", selection: $draftConfig.unit) {
                        ForEach(CustomBalanceUnit.allCases) { unit in
                            Text(unit.displayLabel).tag(unit)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 132)
                }

                HStack {
                    Text("除以系数")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                    TextField("1", text: $divisorText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 11).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }

                if !isDivisorValid {
                    Text("除以系数需为大于 0 的数字（如 1、100、1000000）")
                        .font(.system(size: 10))
                        .foregroundStyle(NativeStyle.meterCritical)
                } else {
                    Text("默认 1；接口返回分/微美元时可填 100 或 1000000。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .nativeGroupContainer(colorScheme: colorScheme)

            // Action row
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button(isTesting ? "测试中…" : "测试连接") {
                        runCustomTest()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .disabled(isTesting || !urlValidation.isValid || !isKeyPathValid || !isDivisorValid || (endpointChanged && !confirmedDestination))

                    Spacer()

                    Button("保存") {
                        saveCustomProvider()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave || isTesting || (endpointChanged && !confirmedDestination))
                }

                if let testResult {
                    Text(testResult.message)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(testResult.isSuccess ? Color.secondary : NativeStyle.meterWarning)
                }

                if let saveErrorMessage {
                    Text(saveErrorMessage)
                        .font(.system(size: 10.5))
                        .foregroundStyle(NativeStyle.meterCritical)
                }

                if !isNewCustom {
                    Divider()
                        .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                        .padding(.top, 2)

                    HStack {
                        Spacer()
                        Button("删除此接口") {
                            _ = store.deleteCustomProvider(id: draftConfig.id)
                            guard store.provider(id: draftConfig.id) == nil else {
                                saveErrorMessage = "删除失败，接口已保留。请检查钥匙串权限后重试。"
                                return
                            }
                            appState.navigateTo(.settings)
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(NativeStyle.meterCritical)
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Actions

    private func runCLITest() {
        isTesting = true
        testResult = nil
        let isCodex = draftConfig.kind == .codexCLI
        let cliPath = draftConfig.cliPath
        let sessionsDir = draftConfig.sessionsDir
        let generation = testGeneration
        Task {
            let result: ProviderTestResult
            if isCodex {
                result = await appState.quotas.testCodex(customPath: cliPath, customSessionsDir: sessionsDir)
            } else {
                result = await appState.quotas.testAntigravity(customPath: cliPath)
            }
            isTesting = false
            if generation == testGeneration { testResult = result }
        }
    }

    private func runDeepSeekTest() {
        isTesting = true
        testResult = nil
        let urlString = draftConfig.effectiveEndpointURLString
        let draft = keyDraft
        let generation = testGeneration
        Task {
            let result = await appState.quotas.testDeepSeek(urlString: urlString, keyDraft: draft)
            isTesting = false
            if generation == testGeneration { testResult = result }
        }
    }

    private func runCustomTest() {
        isTesting = true
        testResult = nil
        var testConfig = draftConfig
        testConfig.divisor = Double(divisorText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
        let draft = keyDraft
        let generation = testGeneration
        Task {
            let result = await appState.quotas.testCustomProvider(config: testConfig, keyDraft: draft)
            isTesting = false
            if generation == testGeneration { testResult = result }
        }
    }

    private func saveCustomProvider() {
        let validation = ProviderEndpointValidator.validate(draftConfig.endpointURL)
        guard validation.isValid else {
            saveErrorMessage = validation.errorMessage
            return
        }
        guard let divisor = Double(divisorText.trimmingCharacters(in: .whitespacesAndNewlines)),
              divisor.isFinite, divisor > 0 else {
            saveErrorMessage = "除以系数需大于 0"
            return
        }
        saveErrorMessage = nil
        draftConfig.divisor = divisor
        guard appState.quotas.upsertCustomProvider(draftConfig, apiKeyDraft: keyDraft) else {
            saveErrorMessage = "保存失败，请检查密钥和钥匙串权限后重试。"
            return
        }
        keyDraft = ""
        appState.navigateTo(.settings)
    }

    private static func formatDivisor(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "1" }
        if value.truncatingRemainder(dividingBy: 1) == 0 && value < 1_000_000_000_000 {
            return String(format: "%.0f", value)
        }
        return String(value)
    }
}
