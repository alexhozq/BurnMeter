import Darwin
import Foundation
import Testing
@testable import BurnMeter

@Suite("AntigravitySource Tests")
struct AntigravitySourceTests {
    private func makeTempRoots() throws -> (base: URL, appRoot: URL, cliRoot: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("burnmeter-tests-\(UUID().uuidString)", isDirectory: true)
        let appRoot = base.appendingPathComponent("app/brain", isDirectory: true)
        let cliRoot = base.appendingPathComponent("cli/brain", isDirectory: true)
        try FileManager.default.createDirectory(at: appRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cliRoot, withIntermediateDirectories: true)
        return (base, appRoot, cliRoot)
    }

    private func makeTranscriptURL(root: URL, convID: String) throws -> URL {
        let logsDir = root
            .appendingPathComponent(convID, isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        return logsDir.appendingPathComponent("transcript.jsonl", isDirectory: false)
    }

    private func plannerLine(
        createdAt: String,
        model: String = "gemini-4-neon-xhigh",
        input: Int = 1000,
        cache: Int = 3000,
        output: Int = 250,
        step: Int = 1,
        status: String = "DONE"
    ) -> String {
        #"{"type":"PLANNER_RESPONSE","created_at":"\#(createdAt)","model":"\#(model)","input_tokens":\#(input),"cache_read_tokens":\#(cache),"output_tokens":\#(output),"step_index":\#(step),"status":"\#(status)","thinking":"ignored"}"#
    }

    @Test("Discovers App and CLI transcripts, parses fractional & standard timestamps, filters >7d files")
    func discoveryAndTimestampFiltering() async throws {
        let (base, appRoot, cliRoot) = try makeTempRoots()
        defer { try? FileManager.default.removeItem(at: base) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let appFile = try makeTranscriptURL(root: appRoot, convID: "conv-app")
        let appContent = [
            #"{"type":"USER_INPUT","content":"hi"}"#,
            plannerLine(createdAt: "2026-12-25T17:56:07Z", input: 1200, cache: 3600, output: 300, step: 1),
            #"{"type":"GENERIC","note":"skip"}"#,
        ].joined(separator: "\n") + "\n"
        try Data(appContent.utf8).write(to: appFile)

        let cliFile = try makeTranscriptURL(root: cliRoot, convID: "conv-cli")
        let cliContent = plannerLine(
            createdAt: "2026-12-25T17:57:08.450Z",
            model: "gemini-pro-orchestrator-neon",
            input: 800,
            cache: 2400,
            output: 200,
            step: 2
        ) + "\n"
        try Data(cliContent.utf8).write(to: cliFile)

        // Old transcript modified 10 days before `now` should be filtered out.
        let oldFile = try makeTranscriptURL(root: appRoot, convID: "conv-old")
        try Data((plannerLine(createdAt: "2026-12-10T10:00:00Z", step: 1) + "\n").utf8).write(to: oldFile)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-10 * 86_400)],
            ofItemAtPath: oldFile.path
        )
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: appFile.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: cliFile.path)

        let source = AntigravitySource(
            roots: [(.app, appRoot), (.cli, cliRoot)],
            enableFileWatcher: false,
            nowProvider: { now }
        )

        let batch = await source.scanNow(origin: .initial)
        #expect(batch.origin == .initial)
        #expect(batch.isInitial == true)
        #expect(batch.activeFileCount == 2)
        #expect(batch.malformedLineCount == 0)
        #expect(batch.events.count == 2)

        let appEvent = batch.events.first { $0.source == .app }
        #expect(appEvent?.inputTokens == 1200)
        #expect(appEvent?.cacheReadTokens == 3600)
        #expect(appEvent?.outputTokens == 300)
        #expect(appEvent?.totalThroughput == 5100)
        #expect(appEvent?.netUncachedTokens == 1500)
        #expect(abs((appEvent?.cacheHitRate ?? 0) - 0.75) < 1e-9)

        let cliEvent = batch.events.first { $0.source == .cli }
        #expect(cliEvent?.rawModel == "gemini-pro-orchestrator-neon")
        #expect(cliEvent?.stepIndex == 2)
    }

    @Test("Handles incomplete trailing lines and malformed JSON without losing valid rows")
    func incompleteTrailingLineAndMalformedJSON() async throws {
        let (base, appRoot, cliRoot) = try makeTempRoots()
        defer { try? FileManager.default.removeItem(at: base) }

        let now = Date()
        let file = try makeTranscriptURL(root: appRoot, convID: "conv-tail")
        let validLine1 = plannerLine(createdAt: "2026-12-25T17:50:00Z", input: 100, cache: 200, output: 50, step: 1)
        let badLine = "{corrupted json"
        let partialLine = plannerLine(createdAt: "2026-12-25T17:51:00Z", input: 500, cache: 1500, output: 100, step: 2)
        let splitIdx = partialLine.index(partialLine.startIndex, offsetBy: 40)
        let partialPrefix = String(partialLine[..<splitIdx])
        let partialSuffix = String(partialLine[splitIdx...])

        try Data((validLine1 + "\n" + badLine + "\n" + partialPrefix).utf8).write(to: file)

        let source = AntigravitySource(
            roots: [(.app, appRoot), (.cli, cliRoot)],
            enableFileWatcher: false,
            nowProvider: { now }
        )

        let first = await source.scanNow(isInitial: true)
        #expect(first.events.count == 1)
        #expect(first.events[0].stepIndex == 1)
        #expect(first.malformedLineCount == 1)

        // Append the rest of the partial line plus newline.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((partialSuffix + "\n").utf8))
        try handle.close()

        let second = await source.scanNow(isInitial: false)
        #expect(second.origin == .liveTail)
        #expect(second.events.count == 1)
        #expect(second.events[0].stepIndex == 2)
        #expect(second.events[0].inputTokens == 500)
        #expect(second.events[0].cacheReadTokens == 1500)
        #expect(second.malformedLineCount == 1)
    }

    @Test("Resets byte offset on truncation and inode replacement")
    func truncationAndInodeReplacement() async throws {
        let (base, appRoot, cliRoot) = try makeTempRoots()
        defer { try? FileManager.default.removeItem(at: base) }

        let now = Date()
        let file = try makeTranscriptURL(root: appRoot, convID: "conv-rotate")
        let line1 = plannerLine(createdAt: "2026-12-25T17:40:00Z", input: 1000, cache: 4000, output: 500, step: 1) + "\n"
        let line2 = plannerLine(createdAt: "2026-12-25T17:41:00Z", input: 1100, cache: 4100, output: 510, step: 2) + "\n"
        try Data((line1 + line2).utf8).write(to: file)

        let source = AntigravitySource(
            roots: [(.app, appRoot), (.cli, cliRoot)],
            enableFileWatcher: false,
            nowProvider: { now }
        )

        let initial = await source.scanNow(isInitial: true)
        #expect(initial.events.count == 2)

        // Truncate file to a single shorter line.
        let truncatedLine = plannerLine(createdAt: "2026-12-25T17:42:00Z", input: 200, cache: 300, output: 50, step: 10) + "\n"
        try Data(truncatedLine.utf8).write(to: file, options: [])

        let afterTruncate = await source.scanNow(isInitial: false)
        #expect(afterTruncate.events.count == 1)
        #expect(afterTruncate.events[0].stepIndex == 10)

        // Atomic rename replacement guarantees a new inode even with a larger file size.
        let tempReplacement = file.deletingLastPathComponent().appendingPathComponent("replacement.jsonl")
        let rep1 = plannerLine(createdAt: "2026-12-25T17:45:00Z", input: 900, cache: 1900, output: 300, step: 20) + "\n"
        let rep2 = plannerLine(createdAt: "2026-12-25T17:46:00Z", input: 950, cache: 1950, output: 350, step: 21) + "\n"
        try Data((rep1 + rep2).utf8).write(to: tempReplacement)
        #expect(Darwin.rename(tempReplacement.path, file.path) == 0)

        let afterReplace = await source.scanNow(isInitial: false)
        #expect(afterReplace.events.count == 2)
        #expect(afterReplace.events.map(\.stepIndex).sorted() == [20, 21])
    }

    @Test("Decodes optional token fields on ERROR/CANCELED rows and skips 0-token rows")
    func optionalTokensAndZeroTokenFiltering() async throws {
        let (base, appRoot, cliRoot) = try makeTempRoots()
        defer { try? FileManager.default.removeItem(at: base) }

        let now = Date()
        let file = try makeTranscriptURL(root: appRoot, convID: "conv-status")
        let lines = [
            // ERROR row missing cache_read_tokens and output_tokens -> still billed!
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-25T18:00:00Z","model":"gemini-4-neon-xhigh","input_tokens":1400,"step_index":1,"status":"ERROR"}"#,
            // CANCELED row missing input_tokens -> still billed via cache_read_tokens & output_tokens!
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-25T18:01:00Z","model":"gemini-4-carbon-high","cache_read_tokens":9500,"output_tokens":120,"step_index":2,"status":"CANCELED"}"#,
            // 0-token row -> skipped cleanly without malformed error.
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-25T18:02:00Z","model":"gemini-4-neon-xhigh","input_tokens":0,"cache_read_tokens":0,"output_tokens":0,"step_index":3,"status":"ERROR"}"#,
            // Missing all token keys -> sum 0 -> skipped cleanly without malformed error.
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-25T18:03:00Z","model":"gemini-4-neon-xhigh","step_index":4,"status":"CANCELED"}"#,
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: file)

        let source = AntigravitySource(
            roots: [(.app, appRoot), (.cli, cliRoot)],
            enableFileWatcher: false,
            nowProvider: { now }
        )

        let batch = await source.scanNow(origin: .initial)
        #expect(batch.malformedLineCount == 0)
        #expect(batch.events.count == 2)

        let errEvent = batch.events.first { $0.stepIndex == 1 }
        #expect(errEvent?.status == "ERROR")
        #expect(errEvent?.inputTokens == 1400)
        #expect(errEvent?.cacheReadTokens == 0)
        #expect(errEvent?.outputTokens == 0)

        let cancelEvent = batch.events.first { $0.stepIndex == 2 }
        #expect(cancelEvent?.status == "CANCELED")
        #expect(cancelEvent?.inputTokens == 0)
        #expect(cancelEvent?.cacheReadTokens == 9500)
        #expect(cancelEvent?.outputTokens == 120)
    }

    @Test("Distinguishes initial, manualRefresh, sourceToggle, and liveTail batch origins")
    func batchOriginPropagation() async throws {
        let (base, appRoot, cliRoot) = try makeTempRoots()
        defer { try? FileManager.default.removeItem(at: base) }

        let now = Date()
        let appFile = try makeTranscriptURL(root: appRoot, convID: "conv-app")
        try Data((plannerLine(createdAt: "2026-12-25T18:10:00Z", step: 1) + "\n").utf8).write(to: appFile)
        let cliFile = try makeTranscriptURL(root: cliRoot, convID: "conv-cli")
        try Data((plannerLine(createdAt: "2026-12-25T18:11:00Z", step: 2) + "\n").utf8).write(to: cliFile)

        let source = AntigravitySource(
            roots: [(.app, appRoot), (.cli, cliRoot)],
            watchApp: true,
            watchCLI: false,
            enableFileWatcher: false,
            nowProvider: { now }
        )

        let stream = source.eventStream()
        var iterator = stream.makeAsyncIterator()

        let initial = await iterator.next()
        #expect(initial?.origin == .initial)
        #expect(initial?.isInitial == true)
        #expect(initial?.events.count == 1)

        await source.refreshNow()
        let manual = await iterator.next()
        #expect(manual?.origin == .manualRefresh)
        #expect(manual?.isInitial == false)

        await source.setEnabledSources(watchApp: true, watchCLI: true)
        let toggled = await iterator.next()
        #expect(toggled?.origin == .sourceToggle)
        #expect(toggled?.events.count == 1)
        #expect(toggled?.events.first?.source == .cli)

        let live = await source.scanNow(origin: .liveTail)
        #expect(live.origin == .liveTail)

        await source.stop()
    }
}
