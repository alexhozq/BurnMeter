import SwiftUI

struct MeterReading {
    let label: String
    let window: QuotaWindow?
    let now: Date

    var percentage: Double? {
        guard let window, window.reset.map({ $0 > now }) ?? true,
              let n = window.remaining, n.isFinite, (0...100).contains(n) else { return nil }
        return n
    }
    var value: String {
        if let reset = window?.reset, reset <= now { return "待更新" }
        guard let percentage else { return "—" }
        if percentage == 100 { return "满额" }
        if percentage == 0 { return "0%" }
        if percentage < 1 { return "<1%" }
        return "\(min(99, Int(percentage.rounded())))%"
    }
    var countdown: String {
        guard let date = window?.reset, date > now else { return "" }
        let minutes = Int(ceil(min(date.timeIntervalSince(now), 315_360_000) / 60))
        if minutes >= 1440 { return "\(minutes / 1440)天\(minutes % 1440 / 60)时" }
        if minutes >= 60 { return "\(minutes / 60)时\(minutes % 60)分" }
        return "\(minutes)分"
    }
    var color: Color {
        guard let percentage else { return .secondary }
        if percentage == 0 { return .red }
        if percentage < 20 { return .orange }
        switch label {
        case "5h": return Color(red: 47/255, green: 128/255, blue: 237/255)
        case "7d": return Color(red: 39/255, green: 174/255, blue: 96/255)
        default: return .purple
        }
    }
}

struct QuotaMeters: View {
    var title: String
    var readings: [MeterReading]
    @AppStorage(PanelKey.style) private var style = QuotaStyle.rings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            if style == .rings {
                ZStack {
                    ForEach(Array(readings.enumerated()), id: \.offset) { i, item in
                        let size = CGFloat(50 - 14 * i)
                        Circle().stroke(NativeStyle.meterTrack(for: scheme), lineWidth: 5)
                            .frame(width: size, height: size)
                        if let pct = item.percentage, pct > 0 {
                            Circle().trim(from: 0, to: pct / 100)
                                .stroke(item.color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .frame(width: size, height: size)
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: pct)
                        }
                    }
                }.frame(width: 56, height: 56).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                if !title.isEmpty { Text(title).font(.system(size: 12.5, weight: .semibold)) }
                ForEach(readings, id: \.label) { item in
                    VStack(spacing: 3) {
                        HStack(spacing: 5) {
                            Circle().fill(item.color).frame(width: 7, height: 7)
                            Text(item.label).foregroundStyle(.secondary).frame(width: 24, alignment: .leading)
                            Text(item.value).fontWeight(.semibold)
                            Spacer(minLength: 1)
                            if !item.countdown.isEmpty {
                                Text(item.countdown + "后重置").foregroundStyle(.secondary)
                                    .font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.84)
                            }
                        }
                        .font(.system(size: 11.5)).monospacedDigit()
                        if style == .bars {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(NativeStyle.meterTrack(for: scheme))
                                    Capsule().fill(item.color)
                                        .frame(width: geo.size.width * (item.percentage ?? 0) / 100)
                                }
                            }.frame(height: 5)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .help(item.window?.reset?.formatted(date: .complete, time: .standard) ?? "暂无重置时间")
                }
            }
        }
        .padding(.vertical, 3)
    }
}

extension QuotaSnapshot {
    func codexReadings(at date: Date) -> [MeterReading] {
        [("300", "5h"), ("10080", "7d"), ("43200", "30d")].compactMap { id, name in
            guard let window = windows[id] else { return nil }
            return MeterReading(label: name, window: window, now: date)
        }
    }
}
