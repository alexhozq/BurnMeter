import SwiftUI

struct PricingEditorView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var rows: [EditablePricingRow] = []
    @State private var validationMessage: String?
    @State private var isErrorMessage: Bool = false

    private struct EditablePricingRow: Identifiable {
        let id: UUID
        var key: String
        var displayName: String
        let isBuiltIn: Bool
        var isCustomActive: Bool
        var inputText: String
        var cacheReadText: String
        var outputText: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            warningsBanner
            tableHeader

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array($rows.enumerated()), id: \.element.id) { index, $row in
                        if index > 0 {
                            Divider()
                                .opacity(NativeStyle.dividerOpacity(for: colorScheme))
                                .padding(.vertical, 6)
                        }
                        rowContent($row)
                    }
                }
                .nativeGroupContainer(colorScheme: colorScheme, paddingH: 10, paddingV: 8)
            }
            .frame(minHeight: 260, maxHeight: 330)

            footerActions
        }
        .padding(.horizontal, NativeStyle.outerPaddingH)
        .padding(.vertical, NativeStyle.outerPaddingV)
        .frame(width: 340)
        .onAppear(perform: loadDrafts)
    }

    private var header: some View {
        ZStack {
            Text("定价编辑")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            HStack {
                Button {
                    appState.navigateTo(.settings)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .medium))
                        Text("设置")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button("保存") {
                    saveDrafts()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(height: 26)
    }

    @ViewBuilder
    private var warningsBanner: some View {
        if let msg = validationMessage {
            Text(msg)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isErrorMessage ? Color.red : Color.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    (isErrorMessage ? Color.red : Color.orange).opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
        } else if !appState.pricingCatalog.validationWarnings.isEmpty {
            Text(appState.pricingCatalog.validationWarnings.joined(separator: "；"))
                .font(.system(size: 10.5))
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.orange.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
        }
    }

    private var tableHeader: some View {
        HStack(spacing: 4) {
            Text("USD / 1M tokens")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
            Spacer()
            Text("Input")
                .frame(width: 50, alignment: .trailing)
            Text("Cache")
                .frame(width: 50, alignment: .trailing)
            Text("Output")
                .frame(width: 50, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
    }

    private func rowContent(_ row: Binding<EditablePricingRow>) -> some View {
        let item = row.wrappedValue
        let cacheExceedsInput: Bool = {
            guard let inputVal = Double(item.inputText),
                  let cacheVal = Double(item.cacheReadText),
                  inputVal.isFinite, cacheVal.isFinite else {
                return false
            }
            return cacheVal > inputVal
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if item.isBuiltIn {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(item.displayName)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if item.isCustomActive {
                                Text("自定义")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(item.key)
                            .font(.system(size: 9.5).monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                } else {
                    TextField("模型 ID 或前缀", text: row.key)
                        .font(.system(size: 11).monospaced())
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Text("自定义")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Button {
                    if item.isBuiltIn {
                        resetRowToDefault(id: item.id)
                    } else {
                        rows.removeAll { $0.id == item.id }
                    }
                } label: {
                    Text(item.isBuiltIn ? "恢复" : "删除")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(item.isBuiltIn ? Color.secondary : Color.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .opacity(item.isBuiltIn && !item.isCustomActive ? 0.35 : 1.0)
                .disabled(item.isBuiltIn && !item.isCustomActive)
            }

            HStack(spacing: 4) {
                if cacheExceedsInput {
                    Text("Cache 高于 Input")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.orange)
                        .help("Cache 单价高于 Input 单价（软警告，不阻断保存）")
                }
                Spacer(minLength: 0)
                priceField("In", text: row.inputText)
                priceField("Cache", text: row.cacheReadText)
                priceField("Out", text: row.outputText)
            }
        }
    }

    private func priceField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .font(.system(size: 10.5).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(width: 50)
    }

    private var footerActions: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    rows.append(
                        EditablePricingRow(
                            id: UUID(),
                            key: "",
                            displayName: "自定义",
                            isBuiltIn: false,
                            isCustomActive: true,
                            inputText: "1.00",
                            cacheReadText: "0.10",
                            outputText: "5.00"
                        )
                    )
                } label: {
                    Label("添加自定义模型 / 前缀", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .controlSize(.small)
                .buttonStyle(.bordered)

                Spacer()

                Button("全部恢复默认") {
                    restoreAllDefaults()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }

            HStack {
                Button("打开 pricing.json") {
                    appState.openOrCreatePricingOverride()
                }
                .font(.system(size: 10.5))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Spacer()
                Text("原子写入并立即生效")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Actions

    private func loadDrafts() {
        let catalog = appState.pricingCatalog
        let builtIns = PricingCatalog.builtInModelIDs
        let builtInSet = Set(builtIns)

        var draft: [EditablePricingRow] = builtIns.map { modelID in
            let info = catalog.normalize(modelID)
            let overrideRate = catalog.userOverrides[modelID]
            let rate = overrideRate ?? catalog.builtInPricing(for: modelID)
            return EditablePricingRow(
                id: UUID(),
                key: modelID,
                displayName: info.displayName,
                isBuiltIn: true,
                isCustomActive: overrideRate != nil,
                inputText: Self.formatRate(rate.input),
                cacheReadText: Self.formatRate(rate.cacheRead),
                outputText: Self.formatRate(rate.output)
            )
        }

        for key in catalog.userOverrides.keys.sorted() where !builtInSet.contains(key) {
            guard let rate = catalog.userOverrides[key] else { continue }
            let info = catalog.normalize(key)
            draft.append(
                EditablePricingRow(
                    id: UUID(),
                    key: key,
                    displayName: info.displayName,
                    isBuiltIn: false,
                    isCustomActive: true,
                    inputText: Self.formatRate(rate.input),
                    cacheReadText: Self.formatRate(rate.cacheRead),
                    outputText: Self.formatRate(rate.output)
                )
            )
        }

        rows = draft
        validationMessage = nil
        isErrorMessage = false
    }

    private func resetRowToDefault(id: UUID) {
        guard let idx = rows.firstIndex(where: { $0.id == id }) else { return }
        let base = PricingCatalog.defaultCatalog.builtInPricing(for: rows[idx].key)
        rows[idx].inputText = Self.formatRate(base.input)
        rows[idx].cacheReadText = Self.formatRate(base.cacheRead)
        rows[idx].outputText = Self.formatRate(base.output)
        rows[idx].isCustomActive = false
    }

    private func restoreAllDefaults() {
        do {
            try PricingCatalog.saveOverrides([:])
            appState.reloadPricing()
            loadDrafts()
            validationMessage = "已全部恢复内置默认费率"
            isErrorMessage = false
        } catch {
            validationMessage = "恢复失败：\(error.localizedDescription)"
            isErrorMessage = true
        }
    }

    private func saveDrafts() {
        var overridesToSave: [String: ModelPricing] = [:]
        var hasSoftWarning = false

        for idx in rows.indices {
            let key = rows[idx].key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty else {
                validationMessage = "模型 ID / 前缀不能为空"
                isErrorMessage = true
                return
            }
            guard let input = parseNonNegative(rows[idx].inputText),
                  let cacheRead = parseNonNegative(rows[idx].cacheReadText),
                  let output = parseNonNegative(rows[idx].outputText) else {
                validationMessage = "\(key) 的单价须为有限非负数字"
                isErrorMessage = true
                return
            }

            if cacheRead > input {
                hasSoftWarning = true
            }

            let candidate = ModelPricing(input: input, cacheRead: cacheRead, output: output)
            if rows[idx].isBuiltIn {
                let defaultRate = PricingCatalog.defaultCatalog.builtInPricing(for: key)
                let differsFromDefault = abs(candidate.input - defaultRate.input) > 1e-9
                    || abs(candidate.cacheRead - defaultRate.cacheRead) > 1e-9
                    || abs(candidate.output - defaultRate.output) > 1e-9
                if differsFromDefault {
                    overridesToSave[key] = candidate
                    rows[idx].isCustomActive = true
                } else {
                    rows[idx].isCustomActive = false
                }
            } else {
                overridesToSave[key] = candidate
            }
        }

        do {
            try PricingCatalog.saveOverrides(overridesToSave)
            appState.reloadPricing()
            loadDrafts()
            validationMessage = hasSoftWarning ? "已保存（提示：部分模型 Cache 高于 Input）" : "已保存并实时更新定价"
            isErrorMessage = false
        } catch {
            validationMessage = "保存失败：\(error.localizedDescription)"
            isErrorMessage = true
        }
    }

    private func parseNonNegative(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let value = Double(trimmed),
              value.isFinite,
              value >= 0 else {
            return nil
        }
        return value
    }

    private static func formatRate(_ value: Double) -> String {
        if value == value.rounded() {
            return String(format: "%.2f", value)
        }
        let s = String(format: "%.3f", value)
        return s.hasSuffix("0") ? String(s.dropLast()) : s
    }
}
