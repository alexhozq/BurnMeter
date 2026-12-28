import AppKit
import SwiftUI

@MainActor
final class BurnMeterAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppState.shared.startIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.stop()
    }
}

@main
struct BurnMeterApp: App {
    @NSApplicationDelegateAdaptor(BurnMeterAppDelegate.self) private var appDelegate
    @State private var appState = AppState.shared

    @AppStorage(PanelKey.hover) private var hover = FlameDetails.cost

    private var flameHint: String {
        let snapshot = appState.snapshot
        let rate = TokenFormatter.compactRate(snapshot.displayBurnRate)
        let cost = TokenFormatter.currency(snapshot.todayEstimatedCost)
        let daily = TokenFormatter.compactCount(snapshot.todayDisplayTokens)
        switch hover {
        case .minimal: return "BurnMeter"
        case .cost: return "\(rate) · 今日预估 \(cost)"
        case .full:
            return "BurnMeter · \(rate)\n今日 \(daily) tokens · 预估 \(cost)\n5h 自设预算已用 \(TokenFormatter.percent(snapshot.fiveHourUsageRatio))"
        }
    }

    init() {
        Task { @MainActor in
            AppState.shared.startIfNeeded()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(appState: appState)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: appState.flameAnimator.currentFrame)
                    .offset(y: -0.5)
                if let text = appState.menuBarText {
                    Text(text)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(appState.snapshot.isIdle ? .secondary : .primary)
                }
            }
            .help(flameHint)
        }
        .menuBarExtraStyle(.window)
    }
}
