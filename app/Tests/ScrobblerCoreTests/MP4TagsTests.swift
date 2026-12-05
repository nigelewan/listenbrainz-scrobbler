import XCTest

@testable import ScrobblerCore

final class MP4TagsTests: XCTestCase {
    func resource(_ name: String) throws -> String {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "m4a", subdirectory: "Resources")).path
    }

    func testReadsPicardIdentifiersFromALAC() throws {
        let ids = MP4Tags.read(path: try resource("tagged"))

        XCTAssertEqual(ids.recordingMbid, "11111111-1111-4111-8111-111111111111")
        XCTAssertEqual(ids.trackMbid, "22222222-2222-4222-8222-222222222222")
        XCTAssertEqual(ids.releaseMbid, "33333333-3333-4333-8333-333333333333")
        XCTAssertEqual(ids.releaseGroupMbid, "44444444-4444-4444-8444-444444444444")
        XCTAssertEqual(
            ids.artistMbids,
            ["55555555-5555-4555-8555-555555555555", "66666666-6666-4666-8666-666666666666"])
    }

    func testUntaggedFileYieldsNothing() throws {
        XCTAssertEqual(MP4Tags.read(path: try resource("untagged")), MBIDs())
    }

    func testMissingAndEmptyPathsYieldNothing() {
        XCTAssertEqual(MP4Tags.read(path: ""), MBIDs())
        XCTAssertEqual(MP4Tags.read(path: "/nonexistent/file.m4a"), MBIDs())
    }

    func testNonMediaFileYieldsNothing() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString
        try Data("not audio".utf8).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }

        XCTAssertEqual(MP4Tags.read(path: path), MBIDs())
    }

    func testIdsAreExtractedLowercasedDeduplicatedAndSplit() {
        let a = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
        let b = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

        XCTAssertEqual(
            MP4Tags.ids(["\(a); \(b)", a.lowercased(), "not-a-uuid"]),
            [a.lowercased(), b])
    }
}
