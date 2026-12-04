import XCTest
@testable import PhoneToPadLogic

final class FavoriteLogicTests: XCTestCase {
    private func parse(_ json: String) -> Bool {
        FavoriteLogic.isLoved(fromRatingsResponse: Data(json.utf8))
    }

    func testLovedWhenRatingIsOne() {
        XCTAssertTrue(parse(#"{"data":[{"id":"1","type":"ratings","attributes":{"value":1}}]}"#))
    }

    func testNotLovedWhenNoRatingOrDislikedOrBroken() {
        XCTAssertFalse(parse(#"{"data":[]}"#))                                      // 평점 없음
        XCTAssertFalse(parse(#"{"data":[{"attributes":{"value":-1}}]}"#))           // 싫어요
        XCTAssertFalse(parse(#"{"data":[{"attributes":{}}]}"#))
        XCTAssertFalse(parse(#"{}"#))
        XCTAssertFalse(parse("not json"))
    }

    func testLovedBodyIsValidJSONWithValueOne() throws {
        let obj = try JSONSerialization.jsonObject(with: FavoriteLogic.lovedBody) as? [String: Any]
        let attrs = obj?["attributes"] as? [String: Any]
        XCTAssertEqual(attrs?["value"] as? Int, 1)
    }

    func testFavoriteStoreIDFromLibraryAndCatalogItems() {
        XCTAssertEqual(LibraryItem(id: "123", title: "T", storeID: "900").favoriteStoreID, "900")
        XCTAssertEqual(LibraryItem(id: "store:777", title: "T").favoriteStoreID, "777")
        XCTAssertNil(LibraryItem(id: "123", title: "T").favoriteStoreID)               // 로컬 파일
        XCTAssertNil(LibraryItem(id: "123", title: "T", storeID: "").favoriteStoreID)
    }

    func testFavoritePacketsRoundTripAndCompat() throws {
        let cmd = CommandMessage(command: .setFavorite, favorite: FavoriteRequest(storeID: "9", loved: true, title: "T"))
        let back = try JSONDecoder().decode(CommandMessage.self, from: JSONEncoder().encode(cmd))
        XCTAssertEqual(back.favorite, FavoriteRequest(storeID: "9", loved: true, title: "T"))
        let state = Packet(favorite: FavoriteState(storeID: "9", loved: false))
        XCTAssertEqual(state.kind, "favorite")
        XCTAssertEqual(try JSONDecoder().decode(Packet.self, from: JSONEncoder().encode(state)).favorite?.loved, false)
        // 와이어 값 고정 + 이전 빌드의 곡 항목(storeID 없음)도 해석
        XCTAssertEqual(RemoteCommand.setFavorite.rawValue, "setFavorite")
        let oldItem = #"{"id":"5","title":"x"}"#
        XCTAssertNil(try JSONDecoder().decode(LibraryItem.self, from: Data(oldItem.utf8)).storeID)
    }
}
