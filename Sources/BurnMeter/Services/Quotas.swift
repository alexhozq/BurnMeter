import Darwin
import Foundation
import Observation

actor CodexQuotaReader {
    typealias LiveReader = @Sendable (Date) -> (snapshot: QuotaSnapshot, accountId: String?)?

    static let fallbackBinaryPath = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
    static let defaultTimeout: TimeInterval = 5.0

    private struct Cursor {
        let inode: ino_t
        var offset: off_t = 0
        var latest: QuotaSnapshot?
    }

    private var cursors: [URL: Cursor] = [:]
    private let marker = Data("\"token_count\"".utf8)
    private let root: URL
    private let defaults: UserDefaults
    nonisolated let liveReader: LiveReader

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex"),
         defaultsSuite: String? = nil,
         liveReader: @escaping LiveReader = { now in CodexQuotaReader.readLiveViaAppServer(now: now) }) {
        self.defaults = defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        self.root = root
        self.liveReader = liveReader
    }

    nonisolated static func resolveCodexBinary(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fallbackPath: String = CodexQuotaReader.fallbackBinaryPath,
        fileManager: FileManager = .default
    ) -> URL? {
        if let override = environment["CODEX_BIN"], !override.isEmpty,
           fileManager.isExecutableFile(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        if let pathEnv = environment["PATH"], !pathEnv.isEmpty {
            for dir in pathEnv.split(separator: ":") {
                let candidate = URL(fileURLWithPath: String(dir)).appendingPathComponent("codex").path
                if fileManager.isExecutableFile(atPath: candidate) {
                    return URL(fileURLWithPath: candidate)
                }
            }
        }
        if fileManager.isExecutableFile(atPath: fallbackPath) {
            return URL(fileURLWithPath: fallbackPath)
        }
        return nil
    }

    nonisolated static func readLiveViaAppServer(
        executableURL: URL? = resolveCodexBinary(),
        timeout: TimeInterval = defaultTimeout,
        now: Date = Date()
    ) -> (snapshot: QuotaSnapshot, accountId: String?)? {
        guard let executableURL else { return nil }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["app-server"]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        let terminated = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in terminated.signal() }

        do {
            try process.run()
        } catch {
            try? stdinPipe.fileHandleForWriting.close()
            try? stdoutPipe.fileHandleForReading.close()
            return nil
        }

        let stdinWrite = stdinPipe.fileHandleForWriting
        let stdoutRead = stdoutPipe.fileHandleForReading
        _ = fcntl(stdinWrite.fileDescriptor, F_SETNOSIGPIPE, 1)

        defer {
            try? stdinWrite.close()
            try? stdoutRead.close()
            if process.isRunning {
                process.terminate()
                if terminated.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    _ = terminated.wait(timeout: .now() + 0.5)
                }
            } else {
                _ = terminated.wait(timeout: .now() + 0.2)
            }
        }

        let initLine = Data("{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"BurnMeter\",\"version\":\"1.0.0\"}}}\n".utf8)
        let initializedLine = Data("{\"method\":\"initialized\",\"params\":{}}\n".utf8)
        let rateLimitsLine = Data("{\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}\n".utf8)

        guard (try? stdinWrite.write(contentsOf: initLine)) != nil else { return nil }

        let deadline = Date().addingTimeInterval(max(0.1, timeout))
        let fd = stdoutRead.fileDescriptor
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        var sentRateLimitsRequest = false

        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return nil }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let waitMs = Int32(min(Double(Int32.max), max(1.0, remaining * 1000.0)))
            let pollResult = Darwin.poll(&pfd, 1, waitMs)
            if pollResult < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if pollResult == 0 {
                return nil
            }

            if (pfd.revents & Int16(POLLIN)) != 0 || (pfd.revents & Int16(POLLHUP)) != 0 {
                let bytesRead = Darwin.read(fd, &chunk, chunk.count)
                if bytesRead <= 0 {
                    return nil
                }
                buffer.append(contentsOf: chunk[0..<bytesRead])

                while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer.subdata(in: buffer.startIndex..<newlineIndex)
                    buffer.removeSubrange(buffer.startIndex...newlineIndex)
                    guard !lineData.isEmpty,
                          let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                        continue
                    }
                    let msgId = (object["id"] as? NSNumber).flatMap { CFGetTypeID($0) != CFBooleanGetTypeID() ? $0.intValue : nil }
                    if msgId == 1 {
                        if object["error"] != nil { return nil }
                        if !sentRateLimitsRequest {
                            sentRateLimitsRequest = true
                            guard (try? stdinWrite.write(contentsOf: initializedLine)) != nil,
                                  (try? stdinWrite.write(contentsOf: rateLimitsLine)) != nil else {
                                return nil
                            }
                        }
                    } else if msgId == 2 {
                        if object["error"] != nil { return nil }
                        return QuotaParser.codexAppServer(lineData, at: now)
                    }
                }
            }
        }
    }

    func syncAccount(_ accountId: String, now: Date = Date()) -> Bool {
        guard !accountId.isEmpty else { return false }
        let previous = defaults.string(forKey: "quota.codex.account")
        let changed = previous != nil && accountId != previous
        if changed {
            cursors.removeAll()
            defaults.set(now, forKey: "quota.codex.since")
        }
        defaults.set(accountId, forKey: "quota.codex.account")
        return changed
    }

    func readLive(now: Date = Date()) -> (snapshot: QuotaSnapshot?, changedAccount: Bool) {
        guard let live = liveReader(now) else {
            return (nil, false)
        }
        let changed = live.accountId.map { syncAccount($0, now: now) } ?? false
        return (live.snapshot, changed)
    }

    func read() -> (snapshot: QuotaSnapshot?, changedAccount: Bool) {
        // Only the local account identifier participates in cache scoping.
        let auth = try? Data(contentsOf: root.appending(path: "auth.json"))
        let object = auth.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String:Any] }
        let account = (object?["tokens"] as? [String:Any])?["account_id"] as? String ?? ""
        let previous = defaults.string(forKey: "quota.codex.account")
        var changed = false
        if !account.isEmpty {
            changed = previous != nil && account != previous
            if changed {
                cursors.removeAll()
                let changedAt = try? root.appending(path: "auth.json").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                defaults.set(changedAt ?? Date(), forKey: "quota.codex.since")
            }
            defaults.set(account, forKey: "quota.codex.account")
        } else if previous == nil {
            defaults.set("", forKey: "quota.codex.account")
        }
        let since = defaults.object(forKey: "quota.codex.since") as? Date ?? .distantPast
        let dir = root.appending(path: "sessions")
        guard let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else {
            return (nil, changed)
        }
        var active = Set<URL>()
        var latest: QuotaSnapshot?
        for case let file as URL in files where file.pathExtension == "jsonl" {
            active.insert(file)
            var info = stat()
            guard stat(file.path, &info) == 0 else { continue }
            var cursor = cursors[file] ?? Cursor(inode: info.st_ino)
            if cursor.inode != info.st_ino || cursor.offset > info.st_size {
                cursor = Cursor(inode: info.st_ino)
            }
            if cursor.offset < info.st_size {
                guard let stream = fopen(file.path, "rb") else { continue }
                defer { fclose(stream) }
                fseeko(stream, cursor.offset, SEEK_SET)
                var line: UnsafeMutablePointer<CChar>?
                var capacity = 0
                defer { free(line) }
                while ftello(stream) < info.st_size {
                    let count = getline(&line, &capacity, stream)
                    guard count > 0, let line, line[count-1] == 10 else { break }
                    cursor.offset = ftello(stream)
                    let bytes = Data(bytesNoCopy: line, count: count, deallocator: .none)
                    guard bytes.range(of: marker) != nil, let event = QuotaParser.codex(bytes),
                          event.updated >= since, event.updated >= cursor.latest?.updated ?? .distantPast else { continue }
                    cursor.latest = event
                }
                cursors[file] = cursor
            }
            if let item = cursor.latest, item.updated > latest?.updated ?? .distantPast { latest = item }
        }
        cursors = cursors.filter { active.contains($0.key) }
        return (latest, changed)
    }
}

enum AGQuotaReader {
    static func read() -> QuotaSnapshot? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/Applications/Gemini.app/Contents/Helpers/agy")
        process.arguments = ["usage", "--json"]
        let output = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return nil }
        defer { try? FileManager.default.removeItem(at: output) }
        guard let file = try? FileHandle(forWritingTo: output) else { return nil }
        defer { try? file.close() }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = file
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return nil }
        guard ended.wait(timeout: .now() + 25) == .success else {
            if process.isRunning { process.terminate() }
            if ended.wait(timeout: .now() + 1) == .timedOut && process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        guard process.terminationStatus == 0, let bytes = try? Data(contentsOf: output) else { return nil }
        return QuotaParser.antigravity(bytes, at: Date())
    }
}

@Observable @MainActor
final class QuotaStore {
    private static let deepSeekModelDefaultsKey = "quota.deepseek.estimateModel"
    private static let deepSeekPeriodDefaultsKey = "quota.deepseek.estimatePeriod"

    var ag: QuotaSnapshot?
    var codex: QuotaSnapshot?
    var deepSeek: DeepSeekBalanceSnapshot?
    var deepSeekKeySource: DeepSeekKeySource = .none
    var deepSeekError: DeepSeekFetchError?
    var deepSeekRateLimitUntil: Date?
    var agFailed = false
    var codexFailed = false
    var agBusy = false
    var codexBusy = false
    var codexLiveBusy = false
    var deepSeekBusy = false
    var deepSeekEstimateModel: DeepSeekEstimateModel {
        didSet {
            UserDefaults.standard.set(deepSeekEstimateModel.rawValue, forKey: Self.deepSeekModelDefaultsKey)
        }
    }
    var deepSeekEstimatePeriod: DeepSeekEstimatePeriod {
        didSet {
            UserDefaults.standard.set(deepSeekEstimatePeriod.rawValue, forKey: Self.deepSeekPeriodDefaultsKey)
        }
    }

    private let reader: CodexQuotaReader
    private let deepSeekLoader: DeepSeekBalanceClient.DataLoader
    private let keyResolver: () -> (key: String?, source: DeepSeekKeySource)
    private var lastCodexLiveAttempt: Date?
    static let codexLiveRefreshInterval: TimeInterval = 60
    static let codexExpiredRetryInterval: TimeInterval = 15

    init(
        codexReader: CodexQuotaReader = CodexQuotaReader(),
        deepSeekLoader: @escaping DeepSeekBalanceClient.DataLoader = { request in try await URLSession.shared.data(for: request) },
        keyResolver: @escaping () -> (key: String?, source: DeepSeekKeySource) = { DeepSeekBalanceClient.resolveKey() }
    ) {
        self.reader = codexReader
        self.deepSeekLoader = deepSeekLoader
        self.keyResolver = keyResolver
        let savedModel = UserDefaults.standard.string(forKey: Self.deepSeekModelDefaultsKey)
        self.deepSeekEstimateModel = savedModel.flatMap(DeepSeekEstimateModel.init(rawValue:)) ?? .flash
        let savedPeriod = UserDefaults.standard.string(forKey: Self.deepSeekPeriodDefaultsKey)
        self.deepSeekEstimatePeriod = savedPeriod.flatMap(DeepSeekEstimatePeriod.init(rawValue:)) ?? .auto
        self.deepSeekKeySource = keyResolver().source
    }

    func refresh(force: Bool = false) {
        refreshCodex(force: force)
        refreshDeepSeek(force: force)
        guard !agBusy, force || agFailed || Date().timeIntervalSince(ag?.updated ?? .distantPast) >= 60 else { return }
        agBusy = true
        Task {
            let result = await Task.detached(priority: .utility) { AGQuotaReader.read() }.value
            if let result { ag = result }
            agFailed = result == nil
            agBusy = false
        }
    }

    func refreshDeepSeek(force: Bool = false, now: Date = Date()) {
        let resolved = keyResolver()
        deepSeekKeySource = resolved.source
        guard let apiKey = resolved.key, !apiKey.isEmpty else {
            deepSeek = nil
            deepSeekError = nil
            deepSeekRateLimitUntil = nil
            return
        }
        guard !deepSeekBusy else { return }

        // Stop auto-retry on invalidKey (401) until key is updated or user manually refreshes.
        if !force && deepSeekError == .invalidKey {
            return
        }

        // Respect HTTP 429 cooldown window during auto-refresh.
        if !force, let until = deepSeekRateLimitUntil, now < until {
            return
        }

        let stale = now.timeIntervalSince(deepSeek?.updated ?? .distantPast) >= 60
        guard force || deepSeek == nil || deepSeekError != nil || stale else { return }

        deepSeekBusy = true
        let loader = deepSeekLoader
        Task {
            let result = await DeepSeekBalanceClient.fetchBalance(apiKey: apiKey, now: now, loader: loader)
            switch result {
            case .success(let snapshot):
                deepSeek = snapshot
                deepSeekError = nil
                deepSeekRateLimitUntil = nil
            case .failure(let error):
                deepSeekError = error
                if error.shouldClearCachedSnapshot {
                    deepSeek = nil
                }
                if case .rateLimited(let retryAfter) = error {
                    let wait = retryAfter ?? DeepSeekBalanceClient.defaultRateLimitBackoff
                    deepSeekRateLimitUntil = now.addingTimeInterval(wait)
                }
            }
            deepSeekBusy = false
        }
    }

    @discardableResult
    func saveDeepSeekKey(_ key: String) -> Bool {
        let ok = DeepSeekKeychain.save(key)
        if ok {
            deepSeekError = nil
            deepSeekRateLimitUntil = nil
            deepSeekKeySource = .keychain
            refreshDeepSeek(force: true)
        }
        return ok
    }

    @discardableResult
    func clearDeepSeekKey() -> DeepSeekKeySource {
        DeepSeekKeychain.delete()
        let resolved = keyResolver()
        deepSeekKeySource = resolved.source
        deepSeek = nil
        deepSeekError = nil
        deepSeekRateLimitUntil = nil
        if resolved.key != nil {
            refreshDeepSeek(force: true)
        }
        return resolved.source
    }

    func shouldAttemptCodexLiveRefresh(force: Bool, now: Date) -> Bool {
        if force { return true }
        let elapsed = now.timeIntervalSince(lastCodexLiveAttempt ?? .distantPast)
        if elapsed >= Self.codexLiveRefreshInterval { return true }
        if codex?.hasExpiredWindow(at: now) == true && elapsed >= Self.codexExpiredRetryInterval { return true }
        return false
    }

    func refreshCodex(force: Bool = false, allowLive: Bool = true, now: Date = Date()) {
        if !codexBusy {
            codexBusy = true
            let localReader = reader
            Task {
                let result = await localReader.read()
                if result.changedAccount { codex = nil }
                if let sample = result.snapshot, sample.updated >= codex?.updated ?? .distantPast {
                    codex = sample
                    codexFailed = false
                } else if codex == nil {
                    codexFailed = true
                }
                codexBusy = false

                // After local read completes, check again if an expired window appeared and deserves a live refresh.
                if allowLive && !codexLiveBusy && shouldAttemptCodexLiveRefresh(force: force, now: now) {
                    triggerCodexLiveRefresh(now: now)
                }
            }
            return
        }

        if allowLive && !codexLiveBusy && shouldAttemptCodexLiveRefresh(force: force, now: now) {
            triggerCodexLiveRefresh(now: now)
        }
    }

    private func triggerCodexLiveRefresh(now: Date) {
        codexLiveBusy = true
        lastCodexLiveAttempt = now
        let liveReader = reader
        let liveClosure = reader.liveReader
        Task {
            let live = await Task.detached(priority: .utility) {
                liveClosure(now)
            }.value
            if let live {
                let changed = if let accountId = live.accountId, !accountId.isEmpty {
                    await liveReader.syncAccount(accountId, now: now)
                } else {
                    false
                }
                if changed { codex = nil }
                if live.snapshot.updated >= codex?.updated ?? .distantPast {
                    codex = live.snapshot
                    codexFailed = false
                }
            } else if codex == nil {
                codexFailed = true
            }
            codexLiveBusy = false
        }
    }
}
