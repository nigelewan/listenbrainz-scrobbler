import XCTest

@testable import ScrobblerCore

struct MockTransport: HTTPTransport {
    let handler: (String, String, Data?) -> HTTPResult?

    func send(method: String, path: String, body: Data?) -> HTTPResult? {
        handler(method, path, body)
    }
}

final class ClientTests: XCTestCase {
    var path = ""
    var store: Store!

    override func setUpWithError() throws {
        path = NSTemporaryDirectory() + UUID().uuidString + ".sqlite3"
        store = try Store(path: path)
        let current = makeSession()
        try store.checkpoint(Tracker(session: current), current.payload())
    }

    override func tearDown() {
        store = nil
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    func testSuccessSendsOriginalPayloadAndAcknowledges() throws {
        var captured: Data?
        let transport = MockTransport { _, requestPath, body in
            XCTAssertEqual(requestPath, "submit-listens")
            captured = body
            return HTTPResult(status: 200)
        }

        XCTAssertEqual(sendOne(store: store, transport: transport, now: 2000), 0)

        let object = try JSONSerialization.jsonObject(with: XCTUnwrap(captured)) as? [String: Any]
        XCTAssertEqual(object?["listen_type"] as? String, "single")
        let first = (object?["payload"] as? [[String: Any]])?.first
        XCTAssertEqual(first?["listened_at"] as? Int, 1000)
        XCTAssertNil(store.next(now: 3000))
    }

    func testErrorsRetainPayloadAndApplyRetryPolicy() throws {
        let cases: [(Int, [String: String], Double, Double, Bool)] = [
            (429, ["x-ratelimit-reset-in": "90"], 90, 90, false),
            (503, [:], 10, 0, false),
            (401, [:], 300, 300, false),
            (403, [:], 300, 300, false),
            (400, [:], 10, 0, true),
        ]
        for (status, headers, delay, cooldown, blocked) in cases {
            let fresh = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite3")
            let current = makeSession()
            try fresh.checkpoint(Tracker(session: current), current.payload())
            let original = try XCTUnwrap(fresh.next(now: 2000)).payload

            let transport = MockTransport { _, _, _ in HTTPResult(status: status, headers: headers) }
            XCTAssertEqual(sendOne(store: fresh, transport: transport, now: 2000), cooldown, "\(status)")

            XCTAssertNil(fresh.next(now: 2000))
            XCTAssertEqual(try fresh.status().blocked, blocked ? 1 : 0)
            if blocked { try fresh.retry() }
            XCTAssertEqual(fresh.next(now: 2000 + delay)?.payload, original, "\(status)")
        }
    }

    func testNetworkFailureRetainsOriginalListen() throws {
        let original = try XCTUnwrap(store.next(now: 2000)).payload
        let transport = MockTransport { _, _, _ in nil }

        XCTAssertEqual(sendOne(store: store, transport: transport, now: 2000), 0)

        XCTAssertEqual(store.next(now: 2010)?.payload, original)
    }

    func testInvalidRateLimitDelayUsesFiniteBackoff() {
        for value in ["nan", "inf", "-5", "invalid"] {
            let result = HTTPResult(status: 429, headers: ["retry-after": value])
            XCTAssertEqual(classify(result, attempts: 0).cooldown, 60, value)
        }
    }

    func testRetryDelayIsCapped() {
        XCTAssertEqual(retryDelay(attempts: 0), 10)
        XCTAssertEqual(retryDelay(attempts: 20), 900)
    }
}

final class PlayingNowTests: XCTestCase {
    var clockValue = 100.0
    var requests: [(path: String, body: String)] = []
    let state = PlaybackState()

    func transport(status: Int = 200) -> MockTransport {
        MockTransport { [self] _, path, body in
            requests.append((path, String(decoding: body ?? Data(), as: UTF8.self)))
            return HTTPResult(status: status)
        }
    }

    func testSendsOnceThenClearsWhenPlaybackStops() {
        let sender = PlayingNowSender(playback: state, clock: { self.clockValue })
        let http = transport()
        let session = makeSession()

        state.update(session: session, now: clockValue)
        XCTAssertEqual(sender.send(http), 0)
        XCTAssertEqual(sender.send(http), 0)
        XCTAssertEqual(requests.count, 1)
        XCTAssertTrue(requests[0].body.contains("playing_now"))

        state.update(session: nil, now: clockValue)
        XCTAssertEqual(sender.send(http), 0)
        XCTAssertEqual(requests.last?.path, "playing-now/delete")
    }

    func testRateLimitReturnsCooldown() {
        let sender = PlayingNowSender(playback: state, clock: { self.clockValue })
        state.update(session: makeSession(), now: clockValue)
        let limited = MockTransport { _, _, _ in
            HTTPResult(status: 429, headers: ["retry-after": "90"])
        }

        XCTAssertEqual(sender.send(limited), 90)
    }

    func testBlockedClientErrorStopsRetriesForThatPlayback() {
        let sender = PlayingNowSender(playback: state, clock: { self.clockValue })
        state.update(session: makeSession(), now: clockValue)
        let http = transport(status: 400)

        XCTAssertEqual(sender.send(http), 0)
        clockValue += 5000
        state.update(session: makeSession(), now: clockValue)
        XCTAssertEqual(sender.send(http), 0)

        XCTAssertEqual(requests.count, 1)
    }

    func testStalePlaybackIsNotSent() {
        let sender = PlayingNowSender(playback: state, clock: { self.clockValue })
        state.update(session: makeSession(), now: clockValue)
        clockValue += maxGap + 1

        XCTAssertEqual(sender.send(transport()), 0)
        XCTAssertTrue(requests.isEmpty)
    }
}
