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
        XCTAssertEqual(obj?["type"] as? String, "rating")   // type 이 있어야 평점 요청으로 받아들여진다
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

    func testFavoriteBodyMatchesAppleMusicApiShape() throws {
        // POST /v1/me/favorites?ids[songs]=ID 의 본문: {"data":[{"id":ID,"type":"songs","attributes":{"rating":1}}]}
        let obj = try JSONSerialization.jsonObject(with: FavoriteLogic.favoriteBody(storeID: "900")) as? [String: Any]
        let item = (obj?["data"] as? [[String: Any]])?.first
        XCTAssertEqual(item?["id"] as? String, "900")
        XCTAssertEqual(item?["type"] as? String, "songs")
        XCTAssertEqual((item?["attributes"] as? [String: Any])?["rating"] as? Int, 1)
    }

    func testIsFavoriteUsesOverrideFirstThenServerSet() {
        let server: Set<String> = ["1", "2"]
        XCTAssertTrue(FavoriteLogic.isFavorite(storeID: "1", serverSet: server, overrides: [:]))
        XCTAssertFalse(FavoriteLogic.isFavorite(storeID: "3", serverSet: server, overrides: [:]))
        // 방금 추가했지만 서버 목록이 아직 동기화되지 않음 → 덮어쓰기가 우선
        XCTAssertTrue(FavoriteLogic.isFavorite(storeID: "3", serverSet: server, overrides: ["3": true]))
        // 방금 해제했지만 서버 목록에는 아직 남아 있음
        XCTAssertFalse(FavoriteLogic.isFavorite(storeID: "1", serverSet: server, overrides: ["1": false]))
        XCTAssertFalse(FavoriteLogic.isFavorite(storeID: nil, serverSet: server, overrides: [:]))
        XCTAssertFalse(FavoriteLogic.isFavorite(storeID: "", serverSet: server, overrides: [:]))
    }

    func testPrunedOverrides() {
        let now = Date()
        let times = ["a": now, "b": now.addingTimeInterval(-4000), "c": now, "d": now]
        // a: 서버도 추가됨(동기화) → 지운다. b: 아직 다르지만 4000초 지남 → 지운다.
        // c: 아직 다르고 최근 → 유지(기본 1시간). d: 서버에서도 해제 상태 → 지운다.
        let kept = FavoriteLogic.prunedOverrides(["a": true, "b": true, "c": true, "d": false],
                                                 times: times, serverSet: ["a"], now: now)
        XCTAssertEqual(kept, ["c": true])
    }

    func testFavoriteSetPacketRoundTrip() throws {
        let packet = Packet(favoriteSet: FavoriteSetMessage(storeIDs: ["1", "2"], playlistName: "좋아하는 음악"))
        XCTAssertEqual(packet.kind, "favoriteSet")
        let back = try JSONDecoder().decode(Packet.self, from: JSONEncoder().encode(packet))
        XCTAssertEqual(back.favoriteSet?.storeIDs, ["1", "2"])
        XCTAssertEqual(RemoteCommand.requestFavoriteSet.rawValue, "requestFavoriteSet")
    }

    func testIsFavoriteAlsoMatchesLibraryItemIDWhenStoreIDIsMissing() {
        // 곡 ID(storeID)가 없는 곡도 '좋아하는 음악' 목록의 보관함 곡 번호로 별이 표시돼야 한다
        XCTAssertTrue(FavoriteLogic.isFavorite(storeID: nil, itemID: "555", serverSet: [],
                                               serverItemSet: ["555"], overrides: [:]))
        XCTAssertTrue(FavoriteLogic.isFavorite(storeID: "", itemID: "555", serverSet: [],
                                               serverItemSet: ["555"], overrides: [:]))
        XCTAssertFalse(FavoriteLogic.isFavorite(storeID: nil, itemID: "556", serverSet: [],
                                                serverItemSet: ["555"], overrides: [:]))
        // 방금 해제했다면(덮어쓰기) 목록에 아직 남아 있어도 해제가 우선하는 것은 곡 ID 가 있을 때뿐
        XCTAssertFalse(FavoriteLogic.isFavorite(storeID: "9", itemID: nil, serverSet: ["9"],
                                                serverItemSet: [], overrides: ["9": false]))
    }
}
