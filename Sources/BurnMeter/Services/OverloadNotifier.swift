import AppKit
import Foundation
import Observation
import UserNotifications

enum NotificationAuthStatus: String, Sendable, Equatable {
    case unsupported
    case notDetermined
    case authorized
    case denied
}

enum OverloadAlertKind: String, Sendable, Equatable {
    case budget85
    case budget100
    case highRate
}

struct OverloadAlertMessage: Sendable, Equatable {
    let kind: OverloadAlertKind
    let id: String
    let title: String
    let body: String
}

protocol NotificationDelivering: Sendable {
    var isSupported: Bool { get }
    func authorizationStatus() async -> NotificationAuthStatus
    func requestAuthorization() async -> Bool
    func deliver(_ message: OverloadAlertMessage) async -> Bool
    @MainActor func openSettings()
}

struct SystemNotificationDeliverer: NotificationDelivering {
    static let isSupportedInCurrentProcess: Bool = {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }()

    var isSupported: Bool {
        Self.isSupportedInCurrentProcess
    }

    func authorizationStatus() async -> NotificationAuthStatus {
        guard isSupported else { return .unsupported }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    func requestAuthorization() async -> Bool {
        guard isSupported else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func deliver(_ message: OverloadAlertMessage) async -> Bool {
        guard isSupported else { return false }
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default

        let request = UNNotificationRequest(identifier: message.id, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    @MainActor
    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct OverloadAlertState: Sendable, Equatable {
    private(set) var isBudget85Armed: Bool = true
    private(set) var isBudget100Armed: Bool = true
    private(set) var isHighRateArmed: Bool = true
    private(set) var highRateSince: Date?
    private(set) var lastSentAt: [OverloadAlertKind: Date] = [:]

    mutating func evaluate(
        snapshot: DashboardSnapshot,
        config: BurnConfig,
        origin: BatchOrigin,
        isDemoMode: Bool,
        isPopoverVisible: Bool,
        now: Date
    ) -> OverloadAlertMessage? {
        let ratio = snapshot.fiveHourUsageRatio
        let warnThreshold = config.overdriveBudgetRatio
        let warnRearm = max(0.0, warnThreshold - 0.05) // 80% when threshold is 85%
        let overRearm = 0.95

        // Always update re-arm thresholds on dips.
        if ratio < warnRearm {
            isBudget85Armed = true
        }
        if ratio < overRearm {
            isBudget100Armed = true
        }

        // Non-liveTail batches (initial backfill, manual refresh, source toggle):
        // never notify, only sync armed state to current watermark.
        guard origin == .liveTail else {
            if ratio >= 1.0 {
                isBudget100Armed = false
                isBudget85Armed = false
            } else if ratio >= warnThreshold {
                isBudget85Armed = false
            }
            if snapshot.isIdle || isDemoMode {
                highRateSince = nil
                isHighRateArmed = true
            }
            return nil
        }

        // Track sustained high burn rate duration (>= 60s).
        let isAboveBoostMax = !snapshot.isIdle
            && !isDemoMode
            && snapshot.displayBurnRate > config.activePreset.boostMaxTokPerMin
        if isAboveBoostMax {
            if highRateSince == nil {
                highRateSince = now
            }
        } else {
            highRateSince = nil
            isHighRateArmed = true
        }

        let silenced = !config.overloadNotificationsEnabled
            || isDemoMode
            || snapshot.isIdle
            || isPopoverVisible

        let cooldown = max(0, config.overloadNotifyCooldownSeconds)
        func canSend(_ kind: OverloadAlertKind) -> Bool {
            guard !silenced else { return false }
            if let last = lastSentAt[kind], now.timeIntervalSince(last) < cooldown {
                return false
            }
            return true
        }

        // Check 100% overflow crossing first (higher severity supersedes 85%).
        if ratio >= 1.0 && isBudget100Armed {
            isBudget100Armed = false
            isBudget85Armed = false
            if canSend(.budget100) {
                lastSentAt[.budget100] = now
                return OverloadAlertMessage(
                    kind: .budget100,
                    id: "burnmeter.budget100.\(Int(now.timeIntervalSince1970))",
                    title: "BurnMeter · 5h 预算已超额",
                    body: "当前 5h \(config.metricMode.shortLabel) 已达 \(TokenFormatter.percent(ratio))（\(TokenFormatter.compactCount(snapshot.fiveHourTokens)) / \(TokenFormatter.compactCount(snapshot.fiveHourBudget))）。"
                )
            }
            return nil
        }

        // Check 85% warning crossing.
        if ratio >= warnThreshold && isBudget85Armed {
            isBudget85Armed = false
            if canSend(.budget85) {
                lastSentAt[.budget85] = now
                return OverloadAlertMessage(
                    kind: .budget85,
                    id: "burnmeter.budget85.\(Int(now.timeIntervalSince1970))",
                    title: "BurnMeter · 5h 预算接近上限",
                    body: "当前 5h \(config.metricMode.shortLabel) 已达 \(TokenFormatter.percent(ratio))（\(TokenFormatter.compactCount(snapshot.fiveHourTokens)) / \(TokenFormatter.compactCount(snapshot.fiveHourBudget))）。"
                )
            }
            return nil
        }

        // Optional sustained high burn-rate notification (>= 60s above Boost max).
        if config.overloadNotifyOnRate,
           isHighRateArmed,
           let since = highRateSince,
           now.timeIntervalSince(since) >= 60.0 {
            isHighRateArmed = false
            if canSend(.highRate) {
                lastSentAt[.highRate] = now
                return OverloadAlertMessage(
                    kind: .highRate,
                    id: "burnmeter.highrate.\(Int(now.timeIntervalSince1970))",
                    title: "BurnMeter · 持续高燃速告警",
                    body: "当前燃速 \(TokenFormatter.compactRate(snapshot.displayBurnRate)) 已连续超过阈值 60 秒。"
                )
            }
        }

        return nil
    }
}

@MainActor
@Observable
final class OverloadNotifier {
    private let deliverer: any NotificationDelivering
    private(set) var authStatus: NotificationAuthStatus
    private(set) var lastStatusMessage: String?
    private(set) var alertState = OverloadAlertState()

    var isSupported: Bool {
        deliverer.isSupported
    }

    init(deliverer: any NotificationDelivering = SystemNotificationDeliverer()) {
        self.deliverer = deliverer
        self.authStatus = deliverer.isSupported ? .notDetermined : .unsupported
    }

    func refreshAuthorizationStatus() async {
        authStatus = await deliverer.authorizationStatus()
    }

    func enableAndAuthorize() async -> Bool {
        guard deliverer.isSupported else {
            authStatus = .unsupported
            lastStatusMessage = "需从 BurnMeter.app 启动后发送系统通知"
            return false
        }
        let granted = await deliverer.requestAuthorization()
        authStatus = await deliverer.authorizationStatus()
        if !granted {
            lastStatusMessage = "通知权限未开启，请在系统设置中允许 BurnMeter"
        } else {
            lastStatusMessage = nil
        }
        return granted
    }

    func sendTestNotification() async {
        guard deliverer.isSupported else {
            authStatus = .unsupported
            lastStatusMessage = "需从 BurnMeter.app 启动后测试通知"
            return
        }
        let status = await deliverer.authorizationStatus()
        if status == .notDetermined {
            let granted = await deliverer.requestAuthorization()
            authStatus = await deliverer.authorizationStatus()
            guard granted else {
                lastStatusMessage = "通知权限被拒绝"
                return
            }
        } else if status == .denied {
            authStatus = .denied
            lastStatusMessage = "通知权限被拒绝，请在系统设置中开启"
            return
        }
        let msg = OverloadAlertMessage(
            kind: .budget85,
            id: "burnmeter.test.\(UUID().uuidString)",
            title: "BurnMeter · 测试通知",
            body: "过载通知通道正常，将在实时越线且未打开面板时提醒你。"
        )
        let ok = await deliverer.deliver(msg)
        lastStatusMessage = ok ? "已发送测试通知" : "发送测试通知失败"
    }

    func evaluate(
        snapshot: DashboardSnapshot,
        config: BurnConfig,
        origin: BatchOrigin,
        isDemoMode: Bool,
        isPopoverVisible: Bool,
        now: Date = Date()
    ) {
        guard let message = alertState.evaluate(
            snapshot: snapshot,
            config: config,
            origin: origin,
            isDemoMode: isDemoMode,
            isPopoverVisible: isPopoverVisible,
            now: now
        ) else {
            return
        }
        guard deliverer.isSupported else { return }
        let deliverer = self.deliverer
        Task { [weak self] in
            let status = await deliverer.authorizationStatus()
            guard status == .authorized else {
                await MainActor.run {
                    self?.authStatus = status
                }
                return
            }
            _ = await deliverer.deliver(message)
        }
    }

    func openSystemNotificationSettings() {
        deliverer.openSettings()
    }
}
