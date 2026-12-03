import SwiftUI

/// 리모컨: 목록 썸네일 지연 로딩 저장소.
/// 행이 화면에 나타날 때 request(id) → 잠깐 모아서 한 번에 플레이어에 요청 → 응답이 오면 해당 행만 갱신.
/// AppModel 과 분리된 별도 ObservableObject 라서, 진행 위치(초당 갱신) 때문에 행이 다시 그려지지 않는다.
final class ThumbStore: ObservableObject {
    @Published private(set) var images: [String: Data] = [:]
    /// 요청했거나 응답받은 ID (재요청 방지). 아트가 없는 항목도 포함.
    private var requested: Set<String> = []
    /// 응답을 받은 ID (아트 없음 포함)
    private var received: Set<String> = []
    private var batch: [String] = []
    private var flushScheduled = false

    /// 실제 전송 (AppModel 이 연결)
    var send: (([String]) -> Void)?

    func data(for id: String) -> Data? { images[id] }

    /// 화면에 보이는 행이 호출
    func request(_ id: String) {
        guard !requested.contains(id) else { return }
        requested.insert(id)
        batch.append(id)
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.flushScheduled = false
            let ids = self.batch
            self.batch = []
            guard !ids.isEmpty else { return }
            // 한 번에 너무 많이 보내지 않도록 40개씩
            for chunk in stride(from: 0, to: ids.count, by: 40) {
                self.send?(Array(ids[chunk..<min(chunk + 40, ids.count)]))
            }
        }
    }

    func receive(_ entries: [ThumbEntry]) {
        var next = images
        for e in entries {
            received.insert(e.id)
            if let d = e.jpeg { next[e.id] = d }
        }
        images = next
    }

    /// 재연결 시: 요청했지만 응답을 못 받은 것만 다시 요청한다(이미 받은 이미지는 유지).
    func resendMissing() {
        let missing = requested.subtracting(received).sorted()
        for chunk in stride(from: 0, to: missing.count, by: 40) {
            send?(Array(missing[chunk..<min(chunk + 40, missing.count)]))
        }
    }
}
