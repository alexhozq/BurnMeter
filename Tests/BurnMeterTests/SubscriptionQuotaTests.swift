import Foundation
import Testing
@testable import BurnMeter

@Suite struct SubscriptionQuotaTests {
    private func event(_ day: Int, used: Int, limit: String = "codex") -> String {
        """
        {"timestamp":"2026-12-\(day)T00:00:00.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\(limit)","primary":{"window_minutes":10080,"used_percent":6},"secondary":{"window_minutes":300,"used_percent":\(used)},"credits":{"balance":"0"}}}}
        """
    }

    @Test func windowsFollowIdentifiers() throws {
        let data = Data(#"{"command":{"data":{"plan_name":"Google AI Pro","groups":[{"buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":0.21},{"id":"3p-5h","remaining_fraction":1}]},{"buckets":[{"id":"gemini-weekly","remaining_fraction":0.565,"reset_time":"2027-01-01T15:40:54Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":0}]}]}}}"#.utf8)
        let snapshot = try #require(QuotaParser.antigravity(data, at: .now))
        #expect(snapshot.plan == "Google AI Pro")
        #expect(snapshot.windows["3p-5h"]?.remaining == 100)
        #expect(snapshot.windows["3p-weekly"]?.remaining == 21)
        #expect(snapshot.windows["gemini-weekly"]?.label(at: .now) == "57%")
        #expect(snapshot.windows["gemini-weekly"]?.reset != nil)
        #expect(snapshot.windows["gemini-5h"]?.label(at: .now) == "已用尽 0%")
        #expect(snapshot.windows["gemini-5h"]?.reset == nil)
    }

    @Test func missingBucketAndMismatchedWindowIgnored() throws {
        let data = Data(#"{"command":{"data":{"groups":[{"buckets":[{"id":"3p-5h","window":"weekly","remaining_fraction":0.9},{"id":"gemini-weekly","remaining_fraction":0.4}]}]}}}"#.utf8)
        let snapshot = try #require(QuotaParser.antigravity(data, at: .now))
        #expect(snapshot.plan == nil)
        #expect(snapshot.windows["3p-5h"] == nil)
        #expect(snapshot.windows["3p-weekly"] == nil)
        #expect(snapshot.windows["gemini-weekly"]?.remaining == 40)
    }

    @Test func expiredAndMissingAreDistinct() {
        let now = Date()
        #expect(QuotaWindow(remaining: 70, reset: now).label(at: now) == "待更新")
        #expect(QuotaWindow(remaining: nil, reset: nil).label(at: now) == "—")
        #expect(QuotaWindow(remaining: 0.01, reset: nil).label(at: now) == "<1%")
    }

    @Test func independentCodexLimits() throws {
        let raw = event(24, used: 41)
        let snapshot = try #require(QuotaParser.codex(Data(raw.utf8)))
        #expect(snapshot.windows["300"]?.remaining == 59)
        #expect(snapshot.windows["10080"]?.remaining == 94)
        #expect(snapshot.balance == "0")
        #expect(QuotaParser.codex(Data(event(25, used: 100, limit: "other").utf8)) == nil)

        let unlimited = raw.replacingOccurrences(of: #""credits":{"balance":"0"}"#, with: #""credits":{"unlimited":true,"balance":"0"}"#)
        #expect(QuotaParser.codex(Data(unlimited.utf8))?.balance == "不限")

        let missingUsed = raw.replacingOccurrences(of: #""used_percent":41"#, with: #""used_percent":null"#)
        #expect(QuotaParser.codex(Data(missingUsed.utf8))?.windows["300"]?.remaining == nil)

        let withReset = raw.replacingOccurrences(of: #""used_percent":41"#, with: #""used_percent":41,"resets_at":1798273435"#)
        #expect(QuotaParser.codex(Data(withReset.utf8))?.windows["300"]?.reset?.timeIntervalSince1970 == 1798273435)

        let boolMinutes = raw.replacingOccurrences(of: #""window_minutes":300"#, with: #""window_minutes":true"#)
        #expect(QuotaParser.codex(Data(boolMinutes.utf8))?.windows["300"] == nil)
    }

    @Test func incrementalCrossSessionAndAccountChange() async throws {
        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appending(path: id)
        let dir = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        let reader = CodexQuotaReader(root: root, defaultsSuite: id)
        let file = dir.appending(path: "one.jsonl")
        try Data((event(23, used: 10) + "\n" + event(25, used: 20)).utf8).write(to: file)
        try Data((event(24, used: 30) + "\n").utf8).write(to: dir.appending(path: "two.jsonl"))
        #expect(await reader.read().snapshot?.windows["300"]?.remaining == 70)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()
        #expect(await reader.read().snapshot?.windows["300"]?.remaining == 80)
        try Data(#"{"tokens":{"account_id":"second"}}"#.utf8).write(to: root.appending(path: "auth.json"))
        let switched = await reader.read()
        #expect(switched.changedAccount)
        #expect(switched.snapshot == nil)
    }
}
