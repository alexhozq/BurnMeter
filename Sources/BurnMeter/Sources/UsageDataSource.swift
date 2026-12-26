import Foundation

enum BatchOrigin: String, Sendable, Equatable {
    case initial
    case manualRefresh
    case sourceToggle
    case liveTail
}

struct SourceBatch: Sendable, Equatable {
    let sourceID: String
    let events: [UsageEvent]
    let origin: BatchOrigin
    let malformedLineCount: Int
    let activeFileCount: Int

    var isInitial: Bool {
        origin == .initial
    }

    init(
        sourceID: String,
        events: [UsageEvent],
        origin: BatchOrigin,
        malformedLineCount: Int = 0,
        activeFileCount: Int = 0
    ) {
        self.sourceID = sourceID
        self.events = events
        self.origin = origin
        self.malformedLineCount = malformedLineCount
        self.activeFileCount = activeFileCount
    }

    init(
        sourceID: String,
        events: [UsageEvent],
        isInitial: Bool,
        malformedLineCount: Int = 0,
        activeFileCount: Int = 0
    ) {
        self.init(
            sourceID: sourceID,
            events: events,
            origin: isInitial ? .initial : .liveTail,
            malformedLineCount: malformedLineCount,
            activeFileCount: activeFileCount
        )
    }
}

protocol UsageDataSource: Sendable {
    var identifier: String { get }
    func eventStream() -> AsyncStream<SourceBatch>
    func refreshNow() async
    func stop() async
}
