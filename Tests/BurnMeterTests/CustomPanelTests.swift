import Foundation
import Testing
@testable import BurnMeter

@Suite struct CustomPanelTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func meter(_ pct: Double?, seconds: Double? = nil) -> MeterReading {
        MeterReading(label: "5h", window: QuotaWindow(remaining: pct, reset: seconds.map { now.addingTimeInterval($0) }), now: now)
    }

    @Test func meterStates() {
        #expect(meter(100).value == "满额")
        #expect(meter(0).value == "0%")
        #expect(meter(0.3).value == "<1%")
        #expect(meter(99.8).value == "99%")
        #expect(meter(56.5).value == "57%")
        #expect(meter(nil).value == "—")
        #expect(meter(120).percentage == nil)
        #expect(meter(.nan).percentage == nil)
        #expect(meter(90, seconds: -2).value == "待更新")
        #expect(meter(70, seconds: 0).percentage == nil)
    }

    @Test func remainingTime() {
        #expect(meter(70, seconds: 1).countdown == "1分")
        #expect(meter(70, seconds: 3601).countdown == "1时1分")
        #expect(meter(70, seconds: 90000).countdown == "1天1时")
        #expect(meter(70, seconds: -2).countdown.isEmpty)
    }

    @Test func codexMonthly() throws {
        let json = #"{"result":{"rateLimits":{"primary":{"windowDurationMins":43200,"usedPercent":60},"secondary":{"windowDurationMins":300,"usedPercent":23}}}}"#
        let live = try #require(QuotaParser.codexAppServer(Data(json.utf8), at: now)).snapshot
        let items = live.codexReadings(at: now)
        #expect(items.map(\.label) == ["5h", "30d"])
        #expect(items.map(\.value) == ["77%", "40%"])
        let event = #"{"timestamp":"2026-12-28T00:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"window_minutes":43200,"used_percent":50}}}}"#
        let local = try #require(QuotaParser.codex(Data(event.utf8)))
        #expect(local.codexReadings(at: now).first?.value == "50%")
        #expect(QuotaParser.codex(Data(event.replacingOccurrences(of:"43200",with:"60").utf8)) == nil)
    }

    @Test func allCornersAreReachableOnSecondaryDisplay() {
        let screen = CGRect(x: -1700, y: 42, width: 1680, height: 948)
        let size = CGSize(width: 340, height: 530)
        for corner in PanelCorner.allCases {
            let rect = CGRect(origin: corner.origin(size: size, in: screen), size: size)
            #expect(screen.contains(rect))
            #expect(PanelCorner.nearest(to: CGPoint(x: rect.midX, y: rect.midY), in: screen) == corner)
        }
        let small = CGRect(x: 0, y: 0, width: 345, height: 536)
        #expect(small.contains(CGRect(origin: PanelCorner.bottomRight.origin(size: size, in: small), size: size)))
    }

    @Test func rejectDesktopApplicationsAndSymlinks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appendingPathComponent("Antigravity")
        try Data("fixture".utf8).write(to: app)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: app.path)
        let alias = folder.appendingPathComponent("agy")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: app)
        #expect(AGQuotaReader.resolveAGBinary(overridePath: alias.path) == nil)
        #expect(AGQuotaReader.resolveAGBinary(overridePath: folder.path) == nil)
        #expect(AGQuotaReader.isDesktopApp(URL(fileURLWithPath: "/tmp/agy-desktop-helper")))
        #expect(AGQuotaReader.resolveAGBinary(overridePath: "/usr/bin/true") != nil)
    }
}
