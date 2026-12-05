import Foundation

/// 즐겨찾기(Apple Music 별표) 판정/요청 규칙 — 순수 로직(단위 테스트 대상).
/// Apple Music 의 즐겨찾기는 곡의 "평점" 값 1(좋아요)로 저장된다: GET/PUT/DELETE /v1/me/ratings/songs/{id}
enum FavoriteLogic {
    /// GET /v1/me/ratings/songs?ids=ID 의 응답에서 즐겨찾기 여부.
    /// 평점이 없거나(빈 data) 싫어요(-1)거나 해석할 수 없으면 false.
    static func isLoved(fromRatingsResponse data: Data) -> Bool {
        struct Response: Decodable {
            struct Item: Decodable {
                struct Attributes: Decodable { let value: Int? }
                let attributes: Attributes?
            }
            let data: [Item]?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return false }
        return response.data?.first?.attributes?.value == 1
    }

    /// 즐겨찾기 여부: 이 앱이 방금 바꾼 값(덮어쓰기)이 있으면 그것을, 없으면 '좋아하는 음악' 목록(서버 집합)을 따른다.
    static func isFavorite(storeID: String?, serverSet: Set<String>, overrides: [String: Bool]) -> Bool {
        guard let id = storeID, !id.isEmpty else { return false }
        return overrides[id] ?? serverSet.contains(id)
    }

    /// 새로 받은 서버 집합이 덮어쓰기와 이미 같아졌거나(동기화됨) 너무 오래됐으면 덮어쓰기를 지운다.
    /// 즐겨찾기를 바꾼 직후에는 '좋아하는 음악' 목록이 동기화되기 전이라 덮어쓰기가 필요하다.
    static func prunedOverrides(_ overrides: [String: Bool], times: [String: Date],
                                serverSet: Set<String>, now: Date, ttl: TimeInterval = 600) -> [String: Bool] {
        overrides.filter { id, value in
            if serverSet.contains(id) == value { return false }               // 서버도 같은 값 → 불필요
            if let t = times[id], now.timeIntervalSince(t) > ttl { return false }   // 너무 오래됨 → 서버를 따른다
            return true
        }
    }

    /// 평점을 좋아요(1)로 설정(PUT)할 때의 본문
    static let lovedBody = Data(#"{"attributes":{"value":1}}"#.utf8)

    /// 즐겨찾기 API(POST /v1/me/favorites?ids[songs]=ID)의 본문. 본문 없이 보내면 반영되지 않는다.
    static func favoriteBody(storeID: String) -> Data {
        let object: [String: Any] = ["data": [["id": storeID, "type": "songs", "attributes": ["rating": 1]]]]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }
}
