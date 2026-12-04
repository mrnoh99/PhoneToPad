import Foundation
import MusicKit

/// Apple Music 즐겨찾기(별표) — 플레이어(아이패드)의 Apple Music 계정에서 실행한다.
/// 곡 평점 API: GET/PUT/DELETE /v1/me/ratings/songs/{id}. 개발자 토큰·사용자 토큰은 MusicKit 이 붙인다.
enum FavoriteService {
    enum Failure: Error { case notAuthorized, badURL }

    private static func ensureAuthorized() async throws {
        var status = MusicAuthorization.currentStatus
        if status == .notDetermined { status = await MusicAuthorization.request() }
        guard status == .authorized else { throw Failure.notAuthorized }
    }

    private static func url(_ storeID: String, query: Bool) -> URL? {
        let base = "https://api.music.apple.com/v1/me/ratings/songs"
        return query ? URL(string: base + "?ids=" + storeID) : URL(string: base + "/" + storeID)
    }

    /// 지금 즐겨찾기인지 (평점이 없으면 false)
    static func isLoved(storeID: String) async throws -> Bool {
        try await ensureAuthorized()
        guard let url = url(storeID, query: true) else { throw Failure.badURL }
        let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
        return FavoriteLogic.isLoved(fromRatingsResponse: response.data)
    }

    /// 즐겨찾기 추가(PUT 평점 1) / 해제(DELETE)
    static func setLoved(storeID: String, loved: Bool) async throws {
        try await ensureAuthorized()
        guard let url = url(storeID, query: false) else { throw Failure.badURL }
        var request = URLRequest(url: url)
        if loved {
            request.httpMethod = "PUT"
            request.httpBody = FavoriteLogic.lovedBody
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else {
            request.httpMethod = "DELETE"
        }
        _ = try await MusicDataRequest(urlRequest: request).response()
    }
}
