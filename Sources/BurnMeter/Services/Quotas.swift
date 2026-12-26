import Darwin
import Foundation
import Observation

actor CodexQuotaReader {
    private struct Cursor {
        let inode: ino_t
        var offset: off_t = 0
        var latest: QuotaSnapshot?
    }

    private var cursors: [URL: Cursor] = [:]
    private let marker = Data("\"token_count\"".utf8)
    private let root: URL
    private let defaults: UserDefaults

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex"),
         defaultsSuite: String? = nil) {
        self.defaults = defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        self.root = root
    }

    func read() -> (snapshot: QuotaSnapshot?, changedAccount: Bool) {
        // Only the local account identifier participates in cache scoping.
        let auth = try? Data(contentsOf: root.appending(path: "auth.json"))
        let object = auth.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String:Any] }
        let account = (object?["tokens"] as? [String:Any])?["account_id"] as? String ?? ""
        let previous = defaults.string(forKey: "quota.codex.account")
        let changed = previous != nil && account != previous
        if changed {
            cursors.removeAll()
            let changedAt = try? root.appending(path: "auth.json").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            defaults.set(changedAt ?? Date(), forKey: "quota.codex.since")
        }
        defaults.set(account, forKey: "quota.codex.account")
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

    private let reader = CodexQuotaReader()
    private let deepSeekLoader: DeepSeekBalanceClient.DataLoader
    private let keyResolver: () -> (key: String?, source: DeepSeekKeySource)

    init(
        deepSeekLoader: @escaping DeepSeekBalanceClient.DataLoader = { request in try await URLSession.shared.data(for: request) },
        keyResolver: @escaping () -> (key: String?, source: DeepSeekKeySource) = { DeepSeekBalanceClient.resolveKey() }
    ) {
        self.deepSeekLoader = deepSeekLoader
        self.keyResolver = keyResolver
        let savedModel = UserDefaults.standard.string(forKey: Self.deepSeekModelDefaultsKey)
        self.deepSeekEstimateModel = savedModel.flatMap(DeepSeekEstimateModel.init(rawValue:)) ?? .flash
        let savedPeriod = UserDefaults.standard.string(forKey: Self.deepSeekPeriodDefaultsKey)
        self.deepSeekEstimatePeriod = savedPeriod.flatMap(DeepSeekEstimatePeriod.init(rawValue:)) ?? .auto
        self.deepSeekKeySource = keyResolver().source
    }

    func refresh(force: Bool = false) {
        refreshCodex()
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

    func refreshCodex() {
        guard !codexBusy else { return }
        codexBusy = true
        Task {
            let result = await reader.read()
            if result.changedAccount { codex = nil }
            if let sample = result.snapshot, sample.updated >= codex?.updated ?? .distantPast {
                codex = sample
                codexFailed = false
            } else {
                codexFailed = true
            }
            codexBusy = false
        }
    }
}
