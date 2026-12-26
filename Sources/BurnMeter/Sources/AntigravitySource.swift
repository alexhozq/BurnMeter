import CoreServices
import Darwin
import Foundation

final class AntigravitySource: UsageDataSource, @unchecked Sendable {
    let identifier = "antigravity"

    private let worker: Worker

    static var defaultRoots: [(SourceKind, URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            (.app, home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)),
            (.cli, home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true)),
        ]
    }

    init(
        roots: [(SourceKind, URL)] = AntigravitySource.defaultRoots,
        watchApp: Bool = true,
        watchCLI: Bool = true,
        activeWindowSeconds: TimeInterval = 7 * 86_400,
        enableFileWatcher: Bool = true,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.worker = Worker(
            sourceID: "antigravity",
            roots: roots,
            watchApp: watchApp,
            watchCLI: watchCLI,
            activeWindowSeconds: activeWindowSeconds,
            enableFileWatcher: enableFileWatcher,
            nowProvider: nowProvider
        )
    }

    func eventStream() -> AsyncStream<SourceBatch> {
        AsyncStream { continuation in
            let id = UUID()
            let worker = self.worker
            Task {
                await worker.addSubscriber(id: id, continuation: continuation)
            }
            continuation.onTermination = { _ in
                Task {
                    await worker.removeSubscriber(id: id)
                }
            }
        }
    }

    func refreshNow() async {
        let batch = await worker.scan(origin: .manualRefresh)
        await worker.broadcast(batch)
    }

    func stop() async {
        await worker.stop()
    }

    func setEnabledSources(watchApp: Bool, watchCLI: Bool) async {
        await worker.setEnabledSources(watchApp: watchApp, watchCLI: watchCLI)
    }

    /// Exposed internally for deterministic unit testing without timers or FSEvents.
    func scanNow(origin: BatchOrigin) async -> SourceBatch {
        await worker.scan(origin: origin)
    }

    func scanNow(isInitial: Bool) async -> SourceBatch {
        await worker.scan(origin: isInitial ? .initial : .liveTail)
    }

    // MARK: - Actor Worker

    private final class FSEventCallbackBox: @unchecked Sendable {
        let onChange: @Sendable () -> Void
        init(onChange: @escaping @Sendable () -> Void) {
            self.onChange = onChange
        }
    }

    private struct FileTailState {
        let source: SourceKind
        let conversationID: String
        var inode: UInt64
        var byteOffset: UInt64
        var malformedLines: Int = 0
    }

    private struct TypeProbe: Decodable {
        let type: String?
    }

    private struct RawPlannerResponse: Decodable {
        let created_at: String
        let model: String
        let input_tokens: Int?
        let cache_read_tokens: Int?
        let output_tokens: Int?
        let status: String?
        let step_index: Int
    }

    private actor Worker {
        let sourceID: String
        let roots: [(SourceKind, URL)]
        var watchApp: Bool
        var watchCLI: Bool
        let activeWindowSeconds: TimeInterval
        let enableFileWatcher: Bool
        let nowProvider: @Sendable () -> Date

        private var tailStates: [String: FileTailState] = [:]
        private var subscribers: [UUID: AsyncStream<SourceBatch>.Continuation] = [:]
        private var hasRunInitialScan = false
        private var isStopped = false

        nonisolated(unsafe) private var fsEventStream: FSEventStreamRef?
        private let fsEventQueue = DispatchQueue(label: "com.burnmeter.antigravity.fsevents", qos: .utility)
        private var debounceTask: Task<Void, Never>?

        private let isoFractional: ISO8601DateFormatter
        private let isoStandard: ISO8601DateFormatter

        init(
            sourceID: String,
            roots: [(SourceKind, URL)],
            watchApp: Bool,
            watchCLI: Bool,
            activeWindowSeconds: TimeInterval,
            enableFileWatcher: Bool,
            nowProvider: @escaping @Sendable () -> Date
        ) {
            self.sourceID = sourceID
            self.roots = roots
            self.watchApp = watchApp
            self.watchCLI = watchCLI
            self.activeWindowSeconds = activeWindowSeconds
            self.enableFileWatcher = enableFileWatcher
            self.nowProvider = nowProvider

            let frac = ISO8601DateFormatter()
            frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.isoFractional = frac

            let std = ISO8601DateFormatter()
            std.formatOptions = [.withInternetDateTime]
            self.isoStandard = std
        }

        deinit {
            if let stream = fsEventStream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
        }

        func addSubscriber(id: UUID, continuation: AsyncStream<SourceBatch>.Continuation) {
            guard !isStopped else {
                continuation.finish()
                return
            }
            subscribers[id] = continuation

            let isFirst = !hasRunInitialScan
            hasRunInitialScan = true
            let batch = scan(origin: isFirst ? .initial : .manualRefresh)
            continuation.yield(batch)

            if enableFileWatcher && fsEventStream == nil {
                startFileWatcher()
            }
        }

        func removeSubscriber(id: UUID) {
            subscribers.removeValue(forKey: id)
        }

        func setEnabledSources(watchApp: Bool, watchCLI: Bool) {
            let changed = (self.watchApp != watchApp) || (self.watchCLI != watchCLI)
            self.watchApp = watchApp
            self.watchCLI = watchCLI
            guard changed else { return }

            if enableFileWatcher && !isStopped {
                stopFileWatcher()
                startFileWatcher()
            }
            let batch = scan(origin: .sourceToggle)
            broadcast(batch)
        }

        func broadcast(_ batch: SourceBatch) {
            for continuation in subscribers.values {
                continuation.yield(batch)
            }
        }

        func stop() {
            isStopped = true
            debounceTask?.cancel()
            debounceTask = nil
            stopFileWatcher()
            for continuation in subscribers.values {
                continuation.finish()
            }
            subscribers.removeAll()
        }

        func scan(origin: BatchOrigin) -> SourceBatch {
            let now = nowProvider()
            let cutoff = now.addingTimeInterval(-activeWindowSeconds)
            let fm = FileManager.default

            var discoveredEvents: [UsageEvent] = []
            var seenPaths: Set<String> = []
            var activeFileCount = 0

            for (source, rootURL) in roots {
                guard isEnabled(source) else { continue }
                guard let conversationDirs = try? fm.contentsOfDirectory(
                    at: rootURL,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else {
                    continue
                }

                for convDir in conversationDirs {
                    let logURL = convDir
                        .appendingPathComponent(".system_generated", isDirectory: true)
                        .appendingPathComponent("logs", isDirectory: true)
                        .appendingPathComponent("transcript.jsonl", isDirectory: false)
                    let path = logURL.path

                    var st = stat()
                    guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
                        continue
                    }

                    let inode = UInt64(st.st_ino)
                    let fileSize = st.st_size > 0 ? UInt64(st.st_size) : 0
                    let mtime = Date(
                        timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)
                            + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
                    )

                    let alreadyTracked = tailStates[path] != nil
                    // Skip stale files outside the 7-day active window when first discovering them.
                    if !alreadyTracked && mtime < cutoff {
                        continue
                    }

                    seenPaths.insert(path)
                    activeFileCount += 1

                    let conversationID = convDir.lastPathComponent
                    var state = tailStates[path] ?? FileTailState(
                        source: source,
                        conversationID: conversationID,
                        inode: inode,
                        byteOffset: 0
                    )

                    // Reset offset on inode replacement or file truncation.
                    if state.inode != inode || fileSize < state.byteOffset {
                        state.inode = inode
                        state.byteOffset = 0
                        state.malformedLines = 0
                    }

                    if fileSize > state.byteOffset {
                        let (events, consumedBytes, malformedDelta) = readNewLines(
                            at: logURL,
                            fromOffset: state.byteOffset,
                            fileSize: fileSize,
                            source: source,
                            conversationID: conversationID
                        )
                        state.byteOffset += consumedBytes
                        state.malformedLines += malformedDelta
                        discoveredEvents.append(contentsOf: events)
                    }

                    tailStates[path] = state
                }
            }

            // Drop tail states for deleted or disabled sources so re-enabling re-reads cleanly.
            let activeRootPrefixes = roots
                .filter { isEnabled($0.0) }
                .map { $0.1.path }
            tailStates = tailStates.filter { path, _ in
                if seenPaths.contains(path) { return true }
                guard activeRootPrefixes.contains(where: { path.hasPrefix($0) }) else {
                    return false
                }
                return FileManager.default.fileExists(atPath: path)
            }

            let totalMalformed = tailStates.values.reduce(0) { $0 + $1.malformedLines }
            return SourceBatch(
                sourceID: sourceID,
                events: discoveredEvents,
                origin: origin,
                malformedLineCount: totalMalformed,
                activeFileCount: activeFileCount
            )
        }

        private func isEnabled(_ source: SourceKind) -> Bool {
            switch source {
            case .app: return watchApp
            case .cli: return watchCLI
            case .demo: return false
            }
        }

        private func readNewLines(
            at url: URL,
            fromOffset: UInt64,
            fileSize: UInt64,
            source: SourceKind,
            conversationID: String
        ) -> (events: [UsageEvent], consumedBytes: UInt64, malformedDelta: Int) {
            guard fileSize > fromOffset,
                  let handle = try? FileHandle(forReadingFrom: url) else {
                return ([], 0, 0)
            }
            defer {
                try? handle.close()
            }

            do {
                try handle.seek(toOffset: fromOffset)
            } catch {
                return ([], 0, 0)
            }

            let rawData: Data
            do {
                rawData = try handle.readToEnd() ?? Data()
            } catch {
                return ([], 0, 0)
            }

            guard !rawData.isEmpty else { return ([], 0, 0) }

            // Safety: do not advance byte offset past an incomplete trailing line without '\n'.
            guard let lastNewlineIndex = rawData.lastIndex(of: 0x0A) else {
                return ([], 0, 0)
            }

            let consumedCount = lastNewlineIndex - rawData.startIndex + 1
            let completeData = rawData.prefix(consumedCount)

            var events: [UsageEvent] = []
            var malformed = 0
            let decoder = JSONDecoder()

            for lineSlice in completeData.split(separator: 0x0A, omittingEmptySubsequences: true) {
                var trimmedSlice = lineSlice
                if trimmedSlice.last == 0x0D { // Strip trailing '\r' for CRLF lines.
                    trimmedSlice = trimmedSlice.dropLast()
                }
                if trimmedSlice.isEmpty { continue }

                let lineData = Data(trimmedSlice)
                if lineData.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { continue }

                let probe: TypeProbe
                do {
                    probe = try decoder.decode(TypeProbe.self, from: lineData)
                } catch {
                    malformed += 1
                    continue
                }

                guard probe.type == "PLANNER_RESPONSE" else {
                    continue
                }

                let row: RawPlannerResponse
                do {
                    row = try decoder.decode(RawPlannerResponse.self, from: lineData)
                } catch {
                    malformed += 1
                    continue
                }

                guard let timestamp = parseTimestamp(row.created_at) else {
                    malformed += 1
                    continue
                }

                // Decode optional token fields defaulting to 0; include ERROR/CANCELED rows whenever total > 0.
                let inputTokens = max(0, row.input_tokens ?? 0)
                let cacheReadTokens = max(0, row.cache_read_tokens ?? 0)
                let outputTokens = max(0, row.output_tokens ?? 0)
                guard inputTokens + cacheReadTokens + outputTokens > 0 else {
                    continue
                }

                let millis = Int64((timestamp.timeIntervalSince1970 * 1000.0).rounded())
                let id = "\(source.rawValue):\(conversationID):\(row.step_index):\(millis)"

                events.append(
                    UsageEvent(
                        id: id,
                        timestamp: timestamp,
                        source: source,
                        conversationID: conversationID,
                        stepIndex: row.step_index,
                        rawModel: row.model,
                        inputTokens: inputTokens,
                        cacheReadTokens: cacheReadTokens,
                        outputTokens: outputTokens,
                        status: row.status ?? "DONE"
                    )
                )
            }

            return (events, UInt64(consumedCount), malformed)
        }

        private func parseTimestamp(_ raw: String) -> Date? {
            if let date = isoFractional.date(from: raw) {
                return date
            }
            return isoStandard.date(from: raw)
        }

        private func startFileWatcher() {
            let fm = FileManager.default
            var watchPaths: [String] = []
            for (source, rootURL) in roots where isEnabled(source) {
                if fm.fileExists(atPath: rootURL.path) {
                    watchPaths.append(rootURL.path)
                } else {
                    var candidate = rootURL.deletingLastPathComponent()
                    while candidate.path != "/" && !fm.fileExists(atPath: candidate.path) {
                        candidate = candidate.deletingLastPathComponent()
                    }
                    if candidate.path != "/" && !watchPaths.contains(candidate.path) {
                        watchPaths.append(candidate.path)
                    }
                }
            }

            guard !watchPaths.isEmpty else { return }

            let box = FSEventCallbackBox { [weak self] in
                guard let self else { return }
                Task {
                    await self.scheduleDebouncedScan()
                }
            }

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passRetained(box).toOpaque(),
                retain: { info in
                    guard let info else { return nil }
                    _ = Unmanaged<FSEventCallbackBox>.fromOpaque(info).retain()
                    return info
                },
                release: { info in
                    guard let info else { return }
                    Unmanaged<FSEventCallbackBox>.fromOpaque(info).release()
                },
                copyDescription: nil
            )

            let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
                guard let info else { return }
                let callbackBox = Unmanaged<FSEventCallbackBox>.fromOpaque(info).takeUnretainedValue()
                callbackBox.onChange()
            }

            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagIgnoreSelf
            )

            guard let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                watchPaths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.5,
                flags
            ) else {
                if let info = context.info {
                    Unmanaged<FSEventCallbackBox>.fromOpaque(info).release()
                }
                return
            }

            if let info = context.info {
                Unmanaged<FSEventCallbackBox>.fromOpaque(info).release()
            }

            FSEventStreamSetDispatchQueue(stream, fsEventQueue)
            FSEventStreamStart(stream)
            self.fsEventStream = stream
        }

        private func stopFileWatcher() {
            guard let stream = fsEventStream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            fsEventStream = nil
        }

        private func scheduleDebouncedScan() {
            guard !isStopped else { return }
            debounceTask?.cancel()
            debounceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self else { return }
                let batch = await self.scan(origin: .liveTail)
                if !batch.events.isEmpty {
                    await self.broadcast(batch)
                }
            }
        }
    }
}
