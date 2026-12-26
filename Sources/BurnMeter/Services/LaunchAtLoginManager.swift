import Foundation
import Observation
import ServiceManagement

enum LaunchAtLoginStatus: String, Sendable, Equatable {
    case enabled
    case notRegistered
    case requiresApproval
    case notFound
    case unsupportedInDevBinary

    var isOn: Bool {
        self == .enabled || self == .requiresApproval
    }

    var hint: String? {
        switch self {
        case .enabled, .notRegistered:
            nil
        case .requiresApproval:
            "需在「系统设置 → 登录项」中批准启用"
        case .notFound:
            "未找到应用束，请检查 BurnMeter.app 完整性"
        case .unsupportedInDevBinary:
            "需从 BurnMeter.app 启动后启用"
        }
    }
}

@MainActor
@Observable
final class LaunchAtLoginManager {
    private(set) var status: LaunchAtLoginStatus
    private(set) var lastErrorMessage: String?

    let isRunningFromAppBundle: Bool

    init(isRunningFromAppBundle: Bool? = nil) {
        let supported = isRunningFromAppBundle
            ?? (Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil)
        self.isRunningFromAppBundle = supported
        self.status = supported ? .notRegistered : .unsupportedInDevBinary
        if supported {
            refreshStatus()
        }
    }

    func refreshStatus() {
        guard isRunningFromAppBundle else {
            status = .unsupportedInDevBinary
            return
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            status = .enabled
        case .notRegistered:
            status = .notRegistered
        case .requiresApproval:
            status = .requiresApproval
        case .notFound:
            status = .notFound
        @unknown default:
            status = .notRegistered
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard isRunningFromAppBundle else {
            status = .unsupportedInDevBinary
            lastErrorMessage = "需从 BurnMeter.app 启动后启用"
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "更新登录项失败：\(error.localizedDescription)"
        }
        refreshStatus()
    }

    func openSystemSettingsLoginItems() {
        guard isRunningFromAppBundle else { return }
        SMAppService.openSystemSettingsLoginItems()
    }
}
