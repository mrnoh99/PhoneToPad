import XCTest
@testable import PhoneToPadLogic

final class AlbumLogicTests: XCTestCase {
    func testNormalizeIgnoresCaseSymbolsAndAccents() {
        XCTAssertEqual(AlbumLogic.normalize("Think for Yourself - 2020 Mix"),
                       AlbumLogic.normalize("Think For Yourself (2020 Mix)"))
        XCTAssertEqual(AlbumLogic.normalize("Café"), AlbumLogic.normalize("cafe"))
        XCTAssertEqual(AlbumLogic.normalize("  A  B  "), "ab")
        XCTAssertEqual(AlbumLogic.normalize("사랑해, 너를!"), "사랑해너를")      // 한글은 유지
        XCTAssertEqual(AlbumLogic.normalize("!!!"), "")
    }

    func testInLibraryFlagsMatchByNormalizedTitle() {
        let catalog = ["Drive My Car", "Norwegian Wood (This Bird Has Flown)", "Nowhere Man", "Think for Yourself"]
        let library = ["drive my car", "Nowhere Man"]
        XCTAssertEqual(AlbumLogic.inLibrary(catalogTitles: catalog, libraryTitles: library),
                       [true, false, true, false])
        XCTAssertEqual(AlbumLogic.inLibrary(catalogTitles: catalog, libraryTitles: []),
                       [false, false, false, false])
        XCTAssertTrue(AlbumLogic.inLibrary(catalogTitles: [], libraryTitles: library).isEmpty)
    }

    func testAutoShowFullOnlyWhenLibraryIsPartial() {
        XCTAssertTrue(AlbumLogic.shouldAutoShowFull(libraryCount: 4, catalogCount: 12))
        XCTAssertTrue(AlbumLogic.shouldAutoShowFull(libraryCount: 0, catalogCount: 12))   // 보관함에 없는 앨범
        XCTAssertFalse(AlbumLogic.shouldAutoShowFull(libraryCount: 12, catalogCount: 12))
        XCTAssertFalse(AlbumLogic.shouldAutoShowFull(libraryCount: 14, catalogCount: 12)) // 에디션이 다른 경우
        XCTAssertFalse(AlbumLogic.shouldAutoShowFull(libraryCount: 4, catalogCount: 0))   // 카탈로그를 못 받았을 때
    }

    func testCoverageText() {
        XCTAssertEqual(AlbumLogic.coverageText(libraryCount: 4, catalogCount: 12), "보관함 4곡 / 전체 12곡")
        XCTAssertEqual(AlbumLogic.coverageText(libraryCount: 12, catalogCount: 12), "전체 12곡")
        XCTAssertEqual(AlbumLogic.coverageText(libraryCount: 14, catalogCount: 12), "전체 12곡")
        XCTAssertNil(AlbumLogic.coverageText(libraryCount: 4, catalogCount: 0))
    }
}
