import XCTest
@testable import MusicLibrary

final class VideoTrackTests: XCTestCase {
    func testFilmsAreToldFromSongs() {
        XCTAssertTrue(Track(fileName: "Boda/Vivir mi vida.MP4", title: "Vivir mi vida").mayHaveVideo)
        XCTAssertTrue(Track(fileName: "clip.mov", title: "clip").mayHaveVideo)
        XCTAssertFalse(Track(fileName: "Vivir mi vida.mp3", title: "Vivir mi vida").mayHaveVideo)
        XCTAssertFalse(Track(fileName: "sin extension", title: "x").mayHaveVideo)
    }

    func testFilmsCountAsMusicInTheFolder() {
        XCTAssertTrue(LibraryStore.videoExtensions.isSubset(of: LibraryStore.audioExtensions))
    }
}
