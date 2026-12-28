import SwiftUI

enum PanelTheme: String, CaseIterable {
    case system = "自动", light = "浅色", dark = "深色"
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum QuotaStyle: String, CaseIterable {
    case rings = "圆环", bars = "条形"
}

enum FlameDetails: String, CaseIterable {
    case minimal = "极简", cost = "燃速与费用", full = "完整信息"
}

enum PanelKey {
    static let hover = "BurnMeter.panel.hover"
    static let theme = "BurnMeter.panel.theme"
    static let style = "BurnMeter.panel.quotaStyle"
    static let opacity = "BurnMeter.panel.opacity"
}

struct PanelPreferences: View {
    @AppStorage(PanelKey.hover) private var hover = FlameDetails.cost
    @AppStorage(PanelKey.theme) private var theme = PanelTheme.system
    @AppStorage(PanelKey.style) private var style = QuotaStyle.rings
    @AppStorage(PanelKey.opacity) private var opacity = 0.85

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("外观主题", selection: $theme) {
                ForEach(PanelTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("额度样式", selection: $style) {
                ForEach(QuotaStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            HStack {
                Text("磨砂不透明度")
                Slider(value: $opacity, in: 0.35...1, step: 0.05)
                    .accessibilityLabel("磨砂不透明度")
                Text(opacity, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width: 38, alignment: .trailing)
            }
            Picker("火焰悬停", selection: $hover) {
                ForEach(FlameDetails.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .pickerStyle(.segmented)
    }
}
