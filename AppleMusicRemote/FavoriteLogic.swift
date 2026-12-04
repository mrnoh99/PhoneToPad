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

    /// 즐겨찾기로 설정(PUT)할 때의 본문
    static let lovedBody = Data(#"{"attributes":{"value":1}}"#.utf8)
}
