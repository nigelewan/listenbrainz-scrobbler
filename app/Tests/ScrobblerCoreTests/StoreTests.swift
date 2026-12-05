import XCTest

@testable import ScrobblerCore

func makeSession(queued: Bool = false) -> Session {
    Session(
        id: "session1", sample: sample(50), observedAt: 1050, startedAt: 1000, seconds: 50, queued: queued)
}

final class StoreTests: XCTestCase {
    var path = ""

    override func setUp() {
        path = NSTemporaryDirectory() + UUID().uuidString + ".sqlite3"
    }

    override func tearDown() {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    func testRestartKeepsQueueAndPreventsDuplicate() throws {
        let current = makeSession(queued: true)
        do {
            let store = try Store(path: path)
            try store.checkpoint(Tracker(session: current), current.payload())
        }

        do {
            let store = try Store(path: path)
            try store.checkpoint(store.restore(), nil)
            XCTAssertEqual(try store.status().pending, 1)
            XCTAssertEqual(store.next(now: 2000)?.id, current.id)
        }

        XCTAssertEqual(try Store(path: path).restore().session?.queued, true)
    }

    func testFailDefersRetryAndCountsAttempts() throws {
        let current = makeSession()
        let store = try Store(path: path)
        try store.checkpoint(Tracker(session: current), current.payload())

        try store.fail(current.id, error: "HTTP 503", retryAt: 2100)

        XCTAssertNil(store.next(now: 2099))
        XCTAssertEqual(store.next(now: 2100)?.attempts, 1)
    }

    func testAcknowledgementSurvivesReopen() throws {
        let current = makeSession()
        do {
            let store = try Store(path: path)
            try store.checkpoint(Tracker(session: current), current.payload())
            try store.acknowledge(current.id)
        }

        XCTAssertNil(try Store(path: path).next(now: 2000))
    }

    func testBlockedPayloadIsRetainedForManualRetry() throws {
        let current = makeSession()
        let store = try Store(path: path)
        try store.checkpoint(Tracker(session: current), current.payload())

        try store.fail(current.id, error: "HTTP 400", retryAt: 0, blocked: true)

        XCTAssertNil(store.next(now: 2000))
        XCTAssertEqual(try store.status().errors, ["HTTP 400"])

        try store.retry()

        XCTAssertEqual(store.next(now: 2000)?.id, current.id)
    }

    func testCheckpointOfNoSessionRestoresNothing() throws {
        let store = try Store(path: path)
        try store.checkpoint(Tracker(), nil)

        XCTAssertNil(store.restore().session)
    }
}
