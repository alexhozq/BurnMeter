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
        }
        .menuBarExtraStyle(.window)
    }
}
