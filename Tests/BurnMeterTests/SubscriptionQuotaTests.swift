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

    @Test func codexAppServerCamelCaseParsing() throws {
        let now = Date(timeIntervalSince1970: 1_798_290_000)
        let raw = """
        {"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1798308604},"secondary":{"usedPercent":34,"windowDurationMins":10080,"resetsAt":1798860235},"credits":{"hasCredits":false,"unlimited":false,"balance":"25"},"planType":"plus"},"accountId":"acct-123"}}
        """
        let parsed = try #require(QuotaParser.codexAppServer(Data(raw.utf8), at: now))
        #expect(parsed.accountId == "acct-123")
        #expect(parsed.snapshot.plan == "Plus")
        #expect(parsed.snapshot.balance == "25")
        #expect(parsed.snapshot.updated == now)
        #expect(parsed.snapshot.windows["300"]?.remaining == 88)
        #expect(parsed.snapshot.windows["300"]?.reset?.timeIntervalSince1970 == 1_798_308_604)
        #expect(parsed.snapshot.windows["10080"]?.remaining == 66)
        #expect(parsed.snapshot.windows["10080"]?.reset?.timeIntervalSince1970 == 1_798_860_235)

        let unlimited = raw.replacingOccurrences(of: #""unlimited":false"#, with: #""unlimited":true"#)
        #expect(QuotaParser.codexAppServer(Data(unlimited.utf8), at: now)?.snapshot.balance == "不限")

        let wrongLimit = raw.replacingOccurrences(of: #""limitId":"codex""#, with: #""limitId":"other""#)
        #expect(QuotaParser.codexAppServer(Data(wrongLimit.utf8), at: now) == nil)
    }

    @Test func codexBinaryResolutionPrefersEnvThenPathThenFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let envBin = dir.appending(path: "codex-env")
        let pathBin = dir.appending(path: "codex")
        let fallbackBin = dir.appending(path: "codex-fallback")
        for url in [envBin, pathBin, fallbackBin] {
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        let fromEnv = CodexQuotaReader.resolveCodexBinary(
            environment: ["CODEX_BIN": envBin.path, "PATH": dir.path],
            fallbackPath: fallbackBin.path
        )
        #expect(fromEnv?.path == envBin.path)

        let fromPath = CodexQuotaReader.resolveCodexBinary(
            environment: ["PATH": dir.path],
            fallbackPath: fallbackBin.path
        )
        #expect(fromPath?.path == pathBin.path)

        let fromFallback = CodexQuotaReader.resolveCodexBinary(
            environment: ["PATH": "/nonexistent"],
            fallbackPath: fallbackBin.path
        )
        #expect(fromFallback?.path == fallbackBin.path)

        let missing = CodexQuotaReader.resolveCodexBinary(
            environment: ["PATH": "/nonexistent"],
            fallbackPath: "/nonexistent/codex"
        )
        #expect(missing == nil)
    }

    @Test func codexAppServerMockHandshakeAndTimeoutReap() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mockScript = dir.appending(path: "mock-codex")
        let body = """
        #!/usr/bin/env python3
        import json, sys
        for line in sys.stdin:
            msg = json.loads(line)
            if msg.get("id") == 1:
                sys.stdout.write(json.dumps({"id": 1, "result": {"userAgent": "mock"}}) + "\\n")
                sys.stdout.flush()
            elif msg.get("id") == 2:
                sys.stdout.write(json.dumps({"method": "account/updated", "params": {}}) + "\\n")
                sys.stdout.write(json.dumps({"id": 2, "result": {"rateLimits": {"limitId": "codex", "primary": {"usedPercent": 5, "windowDurationMins": 300, "resetsAt": 1798308604}, "secondary": {"usedPercent": 16, "windowDurationMins": 10080, "resetsAt": 1798860235}, "credits": {"unlimited": False, "balance": "0"}, "planType": "plus"}, "accountId": "mock-acct"}}) + "\\n")
                sys.stdout.flush()
        """
        try Data(body.utf8).write(to: mockScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockScript.path)

        let now = Date(timeIntervalSince1970: 1_798_290_000)
        let parsed = try #require(CodexQuotaReader.readLiveViaAppServer(executableURL: mockScript, timeout: 3.0, now: now))
        #expect(parsed.accountId == "mock-acct")
        #expect(parsed.snapshot.windows["300"]?.remaining == 95)
        #expect(parsed.snapshot.windows["10080"]?.remaining == 84)

        let hangScript = dir.appending(path: "hang-codex")
        let pidFile = dir.appending(path: "hang.pid")
        let hangBody = """
        #!/usr/bin/env python3
        import os, time
        with open("\(pidFile.path)", "w") as f:
            f.write(str(os.getpid()))
        time.sleep(30)
        """
        try Data(hangBody.utf8).write(to: hangScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hangScript.path)

        let start = Date()
        let timedOut = CodexQuotaReader.readLiveViaAppServer(executableURL: hangScript, timeout: 0.4, now: now)
        let elapsed = Date().timeIntervalSince(start)
        #expect(timedOut == nil)
        #expect(elapsed < 2.0)

        if let pidText = try? String(contentsOf: pidFile, encoding: .utf8),
           let pid = Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)) {
            #expect(kill(pid, 0) != 0)
        }
    }

    @Test @MainActor func quotaStoreLiveTriggersAndGracefulFallback() async throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var value = 0
            var returnNil = false
            func bump() -> Int {
                lock.lock(); defer { lock.unlock() }
                value += 1
                return value
            }
            func setReturnNil(_ flag: Bool) {
                lock.lock(); defer { lock.unlock() }
                returnNil = flag
            }
            func shouldReturnNil() -> Bool {
                lock.lock(); defer { lock.unlock() }
                return returnNil
            }
        }

        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appending(path: id)
        let sessions = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults.standard.removePersistentDomain(forName: id)
        }

        let counter = Counter()
        let base = Date(timeIntervalSince1970: 1_798_290_000)
        let reader = CodexQuotaReader(root: root, defaultsSuite: id) { now in
            if counter.shouldReturnNil() { return nil }
            let count = counter.bump()
            let reset = count == 1 ? now.addingTimeInterval(300) : now.addingTimeInterval(18_000)
            let snap = QuotaSnapshot(
                windows: [
                    "300": QuotaWindow(remaining: Double(100 - count), reset: reset),
                    "10080": QuotaWindow(remaining: 84, reset: now.addingTimeInterval(500_000))
                ],
                plan: "Plus",
                balance: "0",
                updated: now
            )
            return (snap, "acct-1")
        }

        let store = QuotaStore(codexReader: reader, keyResolver: { (nil, .none) })

        // 1. Initial call triggers live fetch.
        store.refreshCodex(force: false, allowLive: true, now: base)
        try await Task.sleep(for: .milliseconds(120))
        #expect(counter.value == 1)
        #expect(store.codex?.windows["300"]?.remaining == 99)

        // 2. Within 60s and not expired -> does NOT call live again.
        store.refreshCodex(force: false, allowLive: true, now: base.addingTimeInterval(30))
        try await Task.sleep(for: .milliseconds(80))
        #expect(counter.value == 1)

        // 3. After 60s -> triggers live fetch.
        store.refreshCodex(force: false, allowLive: true, now: base.addingTimeInterval(61))
        try await Task.sleep(for: .milliseconds(120))
        #expect(counter.value == 2)
        #expect(store.codex?.windows["300"]?.remaining == 98)

        // 4. Expired window -> auto-triggers live fetch once cooldown (>=15s) passed.
        let expiredSnap = QuotaSnapshot(
            windows: [
                "300": QuotaWindow(remaining: 8, reset: base.addingTimeInterval(70)),
                "10080": QuotaWindow(remaining: 84, reset: base.addingTimeInterval(500_000))
            ],
            plan: "Plus",
            balance: "0",
            updated: base.addingTimeInterval(65)
        )
        store.codex = expiredSnap
        store.refreshCodex(force: false, allowLive: true, now: base.addingTimeInterval(80))
        try await Task.sleep(for: .milliseconds(120))
        #expect(counter.value == 3)
        #expect(store.codex?.windows["300"]?.remaining == 97)

        // 5. force:true always triggers live fetch.
        store.refreshCodex(force: true, allowLive: true, now: base.addingTimeInterval(82))
        try await Task.sleep(for: .milliseconds(120))
        #expect(counter.value == 4)

        // 6. Live failure preserves existing snapshot (graceful degradation).
        counter.setReturnNil(true)
        store.refreshCodex(force: true, allowLive: true, now: base.addingTimeInterval(85))
        try await Task.sleep(for: .milliseconds(120))
        #expect(store.codex?.windows["300"]?.remaining == 96)
    }
}
