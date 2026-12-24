import XCTest
@testable import KiteCore

final class SodaShareImportTests: XCTestCase {
    func testPlaylistIDFromShareURL() {
        XCTAssertEqual(
            SodaMusicClient.playlistID(fromShareText:
                "https://qishui.douyin.com/playlist?playlist_id=7312345678901234567&foo=bar"),
            "7312345678901234567")
        XCTAssertEqual(
            SodaMusicClient.playlistID(fromShareText:
                "分享歌单 https://www.qishui.com/playlist/7312345678901234567 快来听"),
            "7312345678901234567")
        XCTAssertEqual(
            SodaMusicClient.playlistID(fromShareText: "7312345678901234567"),
            "7312345678901234567")
    }

    func testPlaylistIDRejectsGarbage() {
        XCTAssertNil(SodaMusicClient.playlistID(fromShareText: ""))
        XCTAssertNil(SodaMusicClient.playlistID(fromShareText: "hello"))
        XCTAssertNil(SodaMusicClient.playlistID(fromShareText: "123"))
    }
}
