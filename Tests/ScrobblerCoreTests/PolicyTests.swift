import XCTest

@testable import ScrobblerCore

final class PolicyTests: XCTestCase {
    func tagged(genre: String = "Rock", duration: Double = 100) -> Sample {
        Sample(
            state: "playing", title: "Café Song", artist: "The Band", album: "First Album",
            genre: genre, duration: duration, position: 0)
    }

    // MARK: - Threshold

    func testThresholdFractionControlsWhenAListenQualifies() {
        let tracker = Tracker(policy: ScrobblePolicy(thresholdFraction: 0.8))

        XCTAssertTrue(play(tracker, end: 78).isEmpty)
        XCTAssertNotNil(tracker.observe(sample(80), now: 1080))
    }

    func testThresholdStillCapsAtFourMinutes() {
        let tracker = Tracker(policy: ScrobblePolicy(thresholdFraction: 0.9))

        XCTAssertTrue(play(tracker, end: 238, duration: 1000).isEmpty)
        XCTAssertNotNil(tracker.observe(sample(240, duration: 1000), now: 1240))
    }

    // MARK: - Minimum length

    func testTracksShorterThanTheMinimumAreIgnored() {
        let tracker = Tracker(policy: ScrobblePolicy(minimumDuration: 60))

        XCTAssertTrue(play(tracker, end: 44, duration: 45).isEmpty)
        XCTAssertNil(tracker.session)
    }

    func testTrackExactlyAtTheMinimumIsScrobbled() {
        let tracker = Tracker(policy: ScrobblePolicy(minimumDuration: 30))

        XCTAssertEqual(play(tracker, end: 30, duration: 30).count, 1)
    }

    func testDefaultMinimumIsThirtySeconds() {
        XCTAssertEqual(ScrobblePolicy().minimumDuration, 30)
        XCTAssertTrue(play(Tracker(), end: 20, duration: 25).isEmpty)
    }

    // MARK: - Exclusions

    func testEachExclusionFieldMatches() {
        for (field, value) in [
            (ExclusionField.title, "café song"), (.album, "FIRST ALBUM"),
            (.artist, "the band"), (.genre, "rock"),
        ] {
            let policy = ScrobblePolicy(exclusions: [Exclusion(field: field, value: value)])
            XCTAssertTrue(policy.excludes(tagged()), "\(field)")
        }
    }

    func testMatchingIgnoresCaseAccentsAndSurroundingSpaces() {
        let policy = ScrobblePolicy(exclusions: [Exclusion(field: .title, value: "  CAFE song ")])

        XCTAssertTrue(policy.excludes(tagged()))
    }

    func testMatchingIsExactNotSubstring() {
        let policy = ScrobblePolicy(exclusions: [Exclusion(field: .genre, value: "Rock")])

        XCTAssertFalse(policy.excludes(tagged(genre: "Punk Rock")))
    }

    func testEmptyExclusionNeverMatches() {
        let policy = ScrobblePolicy(exclusions: [Exclusion(field: .genre, value: "  ")])

        XCTAssertFalse(policy.excludes(tagged(genre: "")))
    }

    func testExcludedTrackIsNeverTracked() {
        let tracker = Tracker(
            policy: ScrobblePolicy(exclusions: [Exclusion(field: .artist, value: "Artist")]))

        XCTAssertTrue(play(tracker, end: 98).isEmpty)
        XCTAssertNil(tracker.session)
    }

    func testExcludingTheCurrentTrackDropsItsSession() {
        let tracker = Tracker()
        play(tracker, end: 10)
        XCTAssertNotNil(tracker.session)

        tracker.policy.exclusions = [Exclusion(field: .title, value: "Track")]
        _ = tracker.observe(sample(12), now: 1012)

        XCTAssertNil(tracker.session)
    }

    // MARK: - AirPlay

    func testAirPlayDevicesAreSubmittedWhenPresent() throws {
        var playing = sample(0)
        playing.airplay = ["Kitchen", "Office"]

        let json = String(decoding: try JSONEncoder().encode(playing.metadata()), as: UTF8.self)

        XCTAssertTrue(json.contains("\"airplay_devices\":[\"Kitchen\",\"Office\"]"))
    }

    func testAirPlayKeyIsOmittedWhenThereAreNoDevices() throws {
        let json = String(decoding: try JSONEncoder().encode(sample(0).metadata()), as: UTF8.self)

        XCTAssertFalse(json.contains("airplay"))
    }

    func testMusicScriptOutputDecodes() throws {
        let line = """
            {"state":"playing","title":"T","artist":"A","album":"B","genre":"Jazz",\
            "duration":200,"position":3,"path":"/x.m4a","airplay":["Computer","HomePod"]}
            """
        let decoded = try JSONDecoder().decode(Sample.self, from: Data(line.utf8))

        XCTAssertEqual(decoded.genre, "Jazz")
        XCTAssertEqual(decoded.airplay, ["Computer", "HomePod"])
    }

    func testListenCarriesTheDevicesActiveWhenItQualified() {
        let tracker = Tracker()
        for position in stride(from: 0, through: 48, by: 2) {
            var current = sample(Double(position))
            current.airplay = ["Kitchen"]
            _ = tracker.observe(current, now: 1000 + Double(position))
        }

        var qualifying = sample(50)
        qualifying.airplay = ["Kitchen", "Office"]
        let listen = tracker.observe(qualifying, now: 1050)

        XCTAssertEqual(listen?.trackMetadata.additionalInfo.airplayDevices, ["Kitchen", "Office"])
    }
}
