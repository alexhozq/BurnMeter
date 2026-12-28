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
        overridePath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fallbackPath: String = CodexQuotaReader.fallbackBinaryPath,
        fileManager: FileManager = .default
    ) -> URL? {
        if let overridePath, !overridePath.isEmpty {
            let expanded = (overridePath as NSString).expandingTildeInPath
            return fileManager.isExecutableFile(atPath: expanded) ? URL(fileURLWithPath: expanded) : nil
        }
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

    func read(customSessionsDir: String? = nil) -> (snapshot: QuotaSnapshot?, changedAccount: Bool) {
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
        let dir: URL = {
            if let customSessionsDir, !customSessionsDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let expanded = (customSessionsDir.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
                return URL(fileURLWithPath: expanded)
            }
            return root.appending(path: "sessions")
        }()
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
    static let defaultBinaryPath = "/Applications/Gemini.app/Contents/Helpers/agy"

    static func isDesktopApp(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".app") || name.hasSuffix(".exe") ||
            ["antigravity", "gemini", "agy-desktop-helper", "agy-desktop-rtc", "agy-desktop-script", "language_server"].contains(name)
    }

    static func validCLI(_ path: String, manager: FileManager = .default) -> URL? {
        let url = URL(fileURLWithPath: path)
        let target = url.resolvingSymlinksInPath()
        guard !isDesktopApp(url), !isDesktopApp(target),
              (try? target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              manager.isExecutableFile(atPath: target.path) else { return nil }
        return url
    }

    static func resolveAGBinary(
        overridePath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL? {
        if let overridePath, !overridePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (overridePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            return validCLI(expanded, manager: fileManager)
        }
        let userCLI = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy")
        for path in [defaultBinaryPath, "/Applications/Antigravity.app/Contents/Helpers/agy",
                     userCLI.path, "/opt/homebrew/bin/agy", "/usr/local/bin/agy"] {
            if let url = validCLI(path, manager: fileManager) { return url }
        }
        if let pathEnv = environment["PATH"], !pathEnv.isEmpty {
            for dir in pathEnv.split(separator: ":") {
                let candidate = URL(fileURLWithPath: String(dir)).appendingPathComponent("agy").path
                if let url = validCLI(candidate, manager: fileManager) { return url }
            }
        }
        return nil
    }

    static func read(overridePath: String? = nil) -> QuotaSnapshot? {
        guard let executableURL = resolveAGBinary(overridePath: overridePath) else { return nil }
        let process = Process()
        process.executableURL = executableURL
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
    private static let providersDefaultsKey = "quota.providers.v1"

    private(set) var providers: [QuotaProviderConfig]
    private var revisions: [String: UUID] = [:]
    var ag: QuotaSnapshot?
    var codex: QuotaSnapshot?
    var deepSeek: DeepSeekBalanceSnapshot?
    var deepSeekKeySource: DeepSeekKeySource = .none
    var deepSeekError: DeepSeekFetchError?
    var deepSeekRateLimitUntil: Date?
    var customSnapshots: [String: CustomBalanceSnapshot] = [:]
    var customErrors: [String: ProviderFetchError] = [:]
    var customBusy: Set<String> = []
    var customRateLimitUntil: [String: Date] = [:]
    var agFailed = false
    var codexFailed = false
    var agBusy = false
    var codexBusy = false
    var codexLiveBusy = false
    var deepSeekBusy = false
    var deepSeekEstimateModel: DeepSeekEstimateModel {
        didSet {
            defaults.set(deepSeekEstimateModel.rawValue, forKey: Self.deepSeekModelDefaultsKey)
        }
    }
    var deepSeekEstimatePeriod: DeepSeekEstimatePeriod {
        didSet {
            defaults.set(deepSeekEstimatePeriod.rawValue, forKey: Self.deepSeekPeriodDefaultsKey)
        }
    }

    private let reader: CodexQuotaReader
    private let deepSeekLoader: DeepSeekBalanceClient.DataLoader
    private let customLoader: CustomBalanceClient.DataLoader
    private let keyResolver: () -> (key: String?, source: DeepSeekKeySource)
    private let providerKeyLoader: (String) -> String?
    private let providerKeySaver: (String, String) -> Bool
    private let providerKeyDeleter: (String) -> Bool
    private let defaults: UserDefaults
    private var lastCodexLiveAttempt: Date?
    static let codexLiveRefreshInterval: TimeInterval = 60
    static let codexExpiredRetryInterval: TimeInterval = 15

    init(
        codexReader: CodexQuotaReader = CodexQuotaReader(),
        deepSeekLoader: @escaping DeepSeekBalanceClient.DataLoader = { request in try await BalanceTransport.data(for: request) },
        customLoader: @escaping CustomBalanceClient.DataLoader = { request in try await BalanceTransport.data(for: request) },
        keyResolver: @escaping () -> (key: String?, source: DeepSeekKeySource) = { DeepSeekBalanceClient.resolveKey() },
        providerKeyLoader: @escaping (String) -> String? = { ProviderKeychain.load(providerID: $0) },
        providerKeySaver: @escaping (String, String) -> Bool = { ProviderKeychain.save(providerID: $0, key: $1) },
        providerKeyDeleter: @escaping (String) -> Bool = { ProviderKeychain.delete(providerID: $0) },
        defaultsSuite: String? = nil
    ) {
        let storeDefaults = defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        self.defaults = storeDefaults
        self.reader = codexReader
        self.deepSeekLoader = deepSeekLoader
        self.customLoader = customLoader
        self.keyResolver = keyResolver
        self.providerKeyLoader = providerKeyLoader
        self.providerKeySaver = providerKeySaver
        self.providerKeyDeleter = providerKeyDeleter
        if let data = storeDefaults.data(forKey: Self.providersDefaultsKey),
           let decoded = try? JSONDecoder().decode([QuotaProviderConfig].self, from: data) {
            self.providers = QuotaProviderConfig.normalize(decoded)
        } else {
            self.providers = QuotaProviderConfig.builtInDefaults
        }
        let savedModel = storeDefaults.string(forKey: Self.deepSeekModelDefaultsKey)
        self.deepSeekEstimateModel = savedModel.flatMap(DeepSeekEstimateModel.init(rawValue:)) ?? .flash
        let savedPeriod = storeDefaults.string(forKey: Self.deepSeekPeriodDefaultsKey)
        self.deepSeekEstimatePeriod = savedPeriod.flatMap(DeepSeekEstimatePeriod.init(rawValue:)) ?? .auto
        persistProviders()
        self.deepSeekKeySource = resolvedDeepSeek().source
    }

    // MARK: - Provider Config Management

    var customProviders: [QuotaProviderConfig] {
        providers.filter { !$0.isBuiltIn }
    }

    func provider(id: String) -> QuotaProviderConfig? {
        providers.first(where: { $0.id == id })
    }

    func isProviderEnabled(_ id: String) -> Bool {
        provider(id: id)?.isEnabled ?? false
    }

    private func resolvedDeepSeek() -> (key: String?, source: DeepSeekKeySource) {
        guard let config = provider(id: QuotaProviderConfig.deepSeekID) else { return (nil, .none) }
        if !config.isDeepSeekURLCustomized { return keyResolver() }
        guard let key = providerKeyLoader(config.keyAccount) else { return (nil, .none) }
        return (key, .keychain)
    }

    private func resetBalance(_ id: String) {
        revisions[id] = UUID()
        if id == QuotaProviderConfig.deepSeekID {
            deepSeek = nil
            deepSeekError = nil
            deepSeekRateLimitUntil = nil
            deepSeekBusy = false
            deepSeekKeySource = resolvedDeepSeek().source
        } else {
            customSnapshots[id] = nil
            customErrors[id] = nil
            customRateLimitUntil[id] = nil
            customBusy.remove(id)
        }
    }

    private func persistProviders() {
        providers = QuotaProviderConfig.normalize(providers)
        if let data = try? JSONEncoder().encode(providers) {
            defaults.set(data, forKey: Self.providersDefaultsKey)
        }
    }

    func updateProvider(_ config: QuotaProviderConfig) {
        guard let saved = provider(id: config.id), saved.kind == config.kind,
              saved.effectiveEndpointURLString == config.effectiveEndpointURLString else { return }
        let wasEnabled = saved.isEnabled
        if let idx = providers.firstIndex(where: { $0.id == config.id }) {
            providers[idx] = config
        } else {
            providers.append(config)
        }
        persistProviders()

        if !config.isEnabled { revisions[config.id] = UUID() }
        if config.kind == .deepSeekAPI {
            if !config.isEnabled {
                deepSeekBusy = false
            } else if !wasEnabled {
                refreshDeepSeek(force: true)
            }
        } else if config.kind == .customJSONAPI {
            if !config.isEnabled {
                customBusy.remove(config.id)
            } else {
                refreshCustom(providerID: config.id, force: true)
            }
        } else if config.kind == .antigravityCLI && config.isEnabled && !wasEnabled {
            refreshAntigravity(force: true)
        } else if config.kind == .codexCLI && config.isEnabled && !wasEnabled {
            refreshCodex(force: true)
        }
    }

    @discardableResult
    func upsertCustomProvider(
        _ config: QuotaProviderConfig,
        apiKeyDraft: String?,
        saveKeyIfNonEmpty: Bool = true
    ) -> Bool {
        var clean = config
        clean.kind = .customJSONAPI
        clean.name = config.name.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.endpointURL = config.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.jsonKeyPath = config.jsonKeyPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.divisor.isFinite || clean.divisor <= 0 {
            clean.divisor = 1
        }

        guard !clean.id.isEmpty, !clean.id.contains("|"),
              !QuotaProviderConfig.builtInDefaults.contains(where: { $0.id == clean.id }),
              ProviderEndpointValidator.validate(clean.endpointURL).isValid else { return false }
        let previous = provider(id: clean.id)
        let draft = apiKeyDraft?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let changed = previous?.effectiveEndpointURLString != clean.endpointURL
        if saveKeyIfNonEmpty && !draft.isEmpty {
            guard providerKeySaver(clean.keyAccount, draft) else { return false }
        } else if changed, previous != nil {
            guard providerKeyDeleter(clean.keyAccount) else { return false }
        }
        if let idx = providers.firstIndex(where: { $0.id == clean.id }) {
            providers[idx] = clean
        } else {
            providers.append(clean)
        }
        persistProviders()
        resetBalance(clean.id)
        if clean.isEnabled { refreshCustom(providerID: clean.id, force: true) }
        return true
    }

    @discardableResult
    func deleteCustomProvider(id: String) -> Bool {
        guard let target = provider(id: id), !target.isBuiltIn,
              providerKeyDeleter(target.keyAccount) else { return false }
        providers.removeAll { $0.id == id }
        resetBalance(id)
        persistProviders()
        return true
    }

    func providerKeySource(for providerID: String) -> DeepSeekKeySource {
        guard let config = provider(id: providerID) else { return .none }
        if config.kind == .deepSeekAPI { return resolvedDeepSeek().source }
        return providerKeyLoader(config.keyAccount)?.isEmpty == false ? .keychain : .none
    }

    @discardableResult
    func saveDeepSeekProvider(_ config: QuotaProviderConfig, apiKeyDraft: String?) -> Bool {
        guard config.kind == .deepSeekAPI, config.id == QuotaProviderConfig.deepSeekID,
              ProviderEndpointValidator.validate(config.effectiveEndpointURLString).isValid,
              let idx = providers.firstIndex(where: { $0.id == config.id }) else { return false }
        let key = apiKeyDraft?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty, providerKeySaver(config.keyAccount, key) else { return false }
        providers[idx] = config
        persistProviders()
        resetBalance(config.id)
        if config.isEnabled { refreshDeepSeek(force: true) }
        return true
    }

    @discardableResult
    func clearProviderKey(providerID: String) -> Bool {
        guard let config = provider(id: providerID),
              providerKeyDeleter(config.keyAccount) else { return false }
        resetBalance(providerID)
        if config.kind == .deepSeekAPI && config.isEnabled && deepSeekKeySource == .environment {
            refreshDeepSeek(force: true)
        }
        return true
    }

    func providerStatusSummary(for config: QuotaProviderConfig) -> (text: String, isWarning: Bool) {
        guard config.isEnabled else {
            return ("已停用", false)
        }
        switch config.kind {
        case .antigravityCLI:
            if let custom = config.trimmedCLIPath {
                return AGQuotaReader.resolveAGBinary(overridePath: custom) != nil
                    ? ("自定义路径", false)
                    : ("未检测到", true)
            }
            return AGQuotaReader.resolveAGBinary() != nil
                ? ("CLI 自动探测", false)
                : ("未检测到", true)
        case .codexCLI:
            let hasBin = CodexQuotaReader.resolveCodexBinary(overridePath: config.trimmedCLIPath) != nil
            let sessionsURL: URL = {
                if let custom = config.trimmedSessionsDir {
                    return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
                }
                return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/sessions")
            }()
            let hasSessions = FileManager.default.fileExists(atPath: sessionsURL.path)
            if hasBin {
                return ("app-server 实时", false)
            }
            if hasSessions {
                return ("仅本地日志", false)
            }
            return ("未检测到", true)
        case .deepSeekAPI:
            let source = resolvedDeepSeek().source
            if deepSeekError == .invalidKey && source != .none {
                return ("密钥无效", true)
            }
            switch source {
            case .keychain: return ("钥匙串已配置", false)
            case .environment: return ("环境变量", false)
            case .none: return ("未配置", false)
            }
        case .customJSONAPI:
            if customErrors[config.id] == .invalidKey {
                return ("密钥无效", true)
            }
            let source = providerKeySource(for: config.id)
            if source == .keychain {
                return ("钥匙串已配置", false)
            }
            if customSnapshots[config.id] != nil {
                return ("已启用", false)
            }
            if customErrors[config.id] != nil {
                return ("请求失败", true)
            }
            return ("已启用", false)
        }
    }

    // MARK: - Refresh

    func refresh(force: Bool = false) {
        if isProviderEnabled(QuotaProviderConfig.codexID) {
            refreshCodex(force: force)
        }
        if isProviderEnabled(QuotaProviderConfig.deepSeekID) {
            refreshDeepSeek(force: force)
        }
        for custom in customProviders where custom.isEnabled {
            refreshCustom(providerID: custom.id, force: force)
        }
        if isProviderEnabled(QuotaProviderConfig.antigravityID) {
            refreshAntigravity(force: force)
        }
    }

    func refreshAntigravity(force: Bool = false) {
        guard let config = provider(id: QuotaProviderConfig.antigravityID), config.isEnabled else { return }
        guard !agBusy, force || agFailed || Date().timeIntervalSince(ag?.updated ?? .distantPast) >= 60 else { return }
        agBusy = true
        let overridePath = config.trimmedCLIPath
        Task {
            let result = await Task.detached(priority: .utility) { AGQuotaReader.read(overridePath: overridePath) }.value
            if let result { ag = result }
            agFailed = result == nil
            agBusy = false
        }
    }

    func refreshDeepSeek(force: Bool = false, now: Date = Date()) {
        guard let config = provider(id: QuotaProviderConfig.deepSeekID), config.isEnabled else { return }
        let resolved = resolvedDeepSeek()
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

        let validation = ProviderEndpointValidator.validate(config.effectiveEndpointURLString)
        guard case .valid(let endpointURL) = validation else {
            deepSeekError = .invalidResponse
            return
        }

        deepSeekBusy = true
        let loader = deepSeekLoader
        let revision = revisions[config.id]
        Task {
            let result = await DeepSeekBalanceClient.fetchBalance(
                apiKey: apiKey,
                endpointURL: endpointURL,
                now: now,
                loader: loader
            )
            guard revisions[config.id] == revision else { return }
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

    func refreshCustom(providerID: String, force: Bool = false, now: Date = Date()) {
        guard let config = provider(id: providerID), config.kind == .customJSONAPI, config.isEnabled else { return }
        guard !customBusy.contains(providerID) else { return }

        if !force && customErrors[providerID] == .invalidKey {
            return
        }
        if !force, let until = customRateLimitUntil[providerID], now < until {
            return
        }
        let existing = customSnapshots[providerID]
        let stale = now.timeIntervalSince(existing?.updated ?? .distantPast) >= 60
        guard force || existing == nil || customErrors[providerID] != nil || stale else { return }

        let apiKey = providerKeyLoader(config.keyAccount)
        let loader = customLoader
        customBusy.insert(providerID)
        let revision = revisions[config.id]
        Task {
            let result = await CustomBalanceClient.fetchBalance(
                config: config,
                apiKey: apiKey,
                now: now,
                loader: loader
            )
            guard revisions[config.id] == revision else { return }
            switch result {
            case .success(let snapshot):
                customSnapshots[providerID] = snapshot
                customErrors.removeValue(forKey: providerID)
                customRateLimitUntil.removeValue(forKey: providerID)
            case .failure(let error):
                customErrors[providerID] = error
                if error.shouldClearCachedSnapshot {
                    customSnapshots.removeValue(forKey: providerID)
                }
                if case .rateLimited(let retryAfter) = error {
                    let wait = retryAfter ?? CustomBalanceClient.defaultRateLimitBackoff
                    customRateLimitUntil[providerID] = now.addingTimeInterval(wait)
                }
            }
            customBusy.remove(providerID)
        }
    }

    func shouldAttemptCodexLiveRefresh(force: Bool, now: Date) -> Bool {
        if force { return true }
        let elapsed = now.timeIntervalSince(lastCodexLiveAttempt ?? .distantPast)
        if elapsed >= Self.codexLiveRefreshInterval { return true }
        if codex?.hasExpiredWindow(at: now) == true && elapsed >= Self.codexExpiredRetryInterval { return true }
        return false
    }

    func refreshCodex(force: Bool = false, allowLive: Bool = true, now: Date = Date()) {
        guard let config = provider(id: QuotaProviderConfig.codexID), config.isEnabled else { return }
        let customSessionsDir = config.trimmedSessionsDir
        let customCLIPath = config.trimmedCLIPath

        if !codexBusy {
            codexBusy = true
            let localReader = reader
            Task {
                let result = await localReader.read(customSessionsDir: customSessionsDir)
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
                    triggerCodexLiveRefresh(customCLIPath: customCLIPath, now: now)
                }
            }
            return
        }

        if allowLive && !codexLiveBusy && shouldAttemptCodexLiveRefresh(force: force, now: now) {
            triggerCodexLiveRefresh(customCLIPath: customCLIPath, now: now)
        }
    }

    private func triggerCodexLiveRefresh(customCLIPath: String? = nil, now: Date) {
        codexLiveBusy = true
        lastCodexLiveAttempt = now
        let liveReader = reader
        let liveClosure = reader.liveReader
        Task {
            let live = await Task.detached(priority: .utility) {
                if let customCLIPath, !customCLIPath.isEmpty {
                    let binary = CodexQuotaReader.resolveCodexBinary(overridePath: customCLIPath)
                    return CodexQuotaReader.readLiveViaAppServer(executableURL: binary, now: now)
                }
                return liveClosure(now)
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

    // MARK: - Non-blocking Connection Tests

    func testAntigravity(customPath: String) async -> ProviderTestResult {
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let overridePath = trimmed.isEmpty ? nil : trimmed
        guard AGQuotaReader.resolveAGBinary(overridePath: overridePath) != nil else {
            return ProviderTestResult(isSuccess: false, message: "请留空自动探测或选择可执行的 agy CLI，不能选择桌面应用")
        }
        let result = await Task.detached(priority: .utility) {
            AGQuotaReader.read(overridePath: overridePath)
        }.value
        guard let snapshot = result else {
            return ProviderTestResult(isSuccess: false, message: "读取失败")
        }
        let timeText = snapshot.updated.formatted(date: .omitted, time: .shortened)
        return ProviderTestResult(isSuccess: true, message: "成功 · \(timeText)")
    }

    func testCodex(customPath: String, customSessionsDir: String) async -> ProviderTestResult {
        let trimmedCLI = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSessions = customSessionsDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let binary = CodexQuotaReader.resolveCodexBinary(overridePath: trimmedCLI.isEmpty ? nil : trimmedCLI)

        if let binary {
            let live = await Task.detached(priority: .utility) {
                CodexQuotaReader.readLiveViaAppServer(executableURL: binary, now: Date())
            }.value
            if let live {
                let timeText = live.snapshot.updated.formatted(date: .omitted, time: .shortened)
                return ProviderTestResult(isSuccess: true, message: "app-server 成功 · \(timeText)")
            }
        }

        let local = await reader.read(customSessionsDir: trimmedSessions.isEmpty ? nil : trimmedSessions)
        if let snapshot = local.snapshot {
            let timeText = snapshot.updated.formatted(date: .omitted, time: .shortened)
            return ProviderTestResult(isSuccess: true, message: "本地日志成功 · \(timeText)")
        }

        if binary == nil {
            return ProviderTestResult(isSuccess: false, message: "未找到可执行文件或日志")
        }
        return ProviderTestResult(isSuccess: false, message: "读取失败")
    }

    func testDeepSeek(urlString: String, keyDraft: String?) async -> ProviderTestResult {
        let validation = ProviderEndpointValidator.validate(urlString)
        guard case .valid(let url) = validation else {
            return ProviderTestResult(isSuccess: false, message: validation.errorMessage ?? "接口地址无效")
        }
        let trimmedDraft = keyDraft?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let same = provider(id: QuotaProviderConfig.deepSeekID)?.effectiveEndpointURLString == urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = trimmedDraft.isEmpty ? (same ? resolvedDeepSeek().key ?? "" : "") : trimmedDraft
        guard !apiKey.isEmpty else {
            return ProviderTestResult(isSuccess: false, message: "未配置 API Key")
        }

        let result = await DeepSeekBalanceClient.fetchBalance(
            apiKey: apiKey,
            endpointURL: url,
            now: Date(),
            loader: deepSeekLoader
        )
        switch result {
        case .success(let snapshot):
            let formatted = snapshot.primaryBalance?.formattedTotal ?? "已连接"
            return ProviderTestResult(isSuccess: true, message: "正常 · \(formatted)")
        case .failure(let error):
            switch error {
            case .invalidKey: return ProviderTestResult(isSuccess: false, message: "401 密钥无效")
            case .networkFailure: return ProviderTestResult(isSuccess: false, message: "超时或无法连接")
            default: return ProviderTestResult(isSuccess: false, message: error.userMessage)
            }
        }
    }

    func testCustomProvider(config: QuotaProviderConfig, keyDraft: String?) async -> ProviderTestResult {
        let validation = ProviderEndpointValidator.validate(config.endpointURL)
        guard case .valid = validation else {
            return ProviderTestResult(isSuccess: false, message: validation.errorMessage ?? "接口地址无效")
        }
        let trimmedDraft = keyDraft?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard config.kind == .customJSONAPI, !QuotaProviderConfig.builtInDefaults.contains(where: { $0.id == config.id }) else {
            return ProviderTestResult(isSuccess: false, message: "接口标识无效")
        }
        let saved = provider(id: config.id)
        let same = saved?.effectiveEndpointURLString == config.effectiveEndpointURLString
        let apiKey: String? = trimmedDraft.isEmpty ? (same ? providerKeyLoader(config.keyAccount) : nil) : trimmedDraft
        let result = await CustomBalanceClient.fetchBalance(
            config: config,
            apiKey: apiKey,
            now: Date(),
            loader: customLoader
        )
        switch result {
        case .success(let snapshot):
            if config.divisor != 1 {
                return ProviderTestResult(isSuccess: true, message: "预览：\(snapshot.formattedValue)（原始 \(snapshot.rawString)）")
            }
            return ProviderTestResult(isSuccess: true, message: "预览：\(snapshot.formattedValue)（原始 \(snapshot.rawString)）")
        case .failure(let error):
            return ProviderTestResult(isSuccess: false, message: error.userMessage)
        }
    }
}
