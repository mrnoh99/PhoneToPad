import XCTest
@testable import PhoneToPadLogic

final class QueueLogicTests: XCTestCase {
    private func entry(_ id: String) -> QueueEntry { QueueEntry(id: id, title: "T\(id)") }
    private var queue: [QueueEntry] { ["1", "2", "3", "4"].map(entry) }
    private func cur(_ item: String? = nil, store: String? = nil) -> QueueLogic.Current {
        QueueLogic.Current(itemID: item, storeID: store)
    }

    func testIndexByItemIDAndStoreID() {
        XCTAssertEqual(QueueLogic.index(of: cur("3"), in: queue), 2)
        let streaming = [entry("store:900"), entry("store:901")]
        XCTAssertEqual(QueueLogic.index(of: cur(nil, store: "901"), in: streaming), 1)
        XCTAssertNil(QueueLogic.index(of: cur("99"), in: queue))
        XCTAssertNil(QueueLogic.index(of: cur(), in: queue))
        // storeID 로 라이브러리 항목 ID 와 우연히 같아도 접두사 때문에 섞이지 않는다
        XCTAssertNil(QueueLogic.index(of: cur(nil, store: "3"), in: queue))
    }

    func testUpcomingStartsAtCurrentAndIsEmptyWhenUnknown() {
        XCTAssertEqual(QueueLogic.upcoming(queue, cur: cur("2")).map(\.id), ["2", "3", "4"])
        // 다른 곡을 재생 중이면 낡은 큐를 보여주지 않는다 (예전 비틀즈 곡이 계속 나타나던 버그)
        XCTAssertTrue(QueueLogic.upcoming(queue, cur: cur("999")).isEmpty)
        XCTAssertTrue(QueueLogic.upcoming([], cur: cur("1")).isEmpty)
    }

    func testNext() {
        XCTAssertEqual(QueueLogic.next(queue, cur: cur("1"))?.id, "2")
        XCTAssertNil(QueueLogic.next(queue, cur: cur("4")))      // 마지막 곡
        XCTAssertNil(QueueLogic.next(queue, cur: cur("999")))    // 큐에 없는 곡
    }

    func testForeignDetectionWaitsForGrace() {
        // 큐를 막 만든 직후(4초 이내)에는 아직 이전 곡이 재생 중일 수 있어 판단을 미룬다
        XCTAssertFalse(QueueLogic.isForeign(entries: queue, cur: cur("999"), age: 1))
        XCTAssertTrue(QueueLogic.isForeign(entries: queue, cur: cur("999"), age: 10))
        XCTAssertFalse(QueueLogic.isForeign(entries: queue, cur: cur("2"), age: 10))
        XCTAssertFalse(QueueLogic.isForeign(entries: [], cur: cur("999"), age: 10))
        // 아무 곡도 재생 중이 아니어도(식별 불가) 오래된 큐는 낡은 것
        XCTAssertTrue(QueueLogic.isForeign(entries: queue, cur: cur(), age: 10))
    }

    func testInsertNextGoesRightAfterCurrent() {
        let out = QueueLogic.inserting(entry("x"), into: queue, next: true, cur: cur("2"), seed: nil)
        XCTAssertEqual(out.map(\.id), ["1", "2", "x", "3", "4"])
    }

    func testInsertLaterGoesToEnd() {
        let out = QueueLogic.inserting(entry("x"), into: queue, next: false, cur: cur("2"), seed: nil)
        XCTAssertEqual(out.map(\.id), ["1", "2", "3", "4", "x"])
    }

    func testInsertNextTwiceStacksNewestFirst() {
        // Apple 의 prepend 와 같이, 나중에 추가한 곡이 지금 곡 바로 뒤에 온다
        var q = QueueLogic.inserting(entry("a"), into: queue, next: true, cur: cur("1"), seed: nil)
        q = QueueLogic.inserting(entry("b"), into: q, next: true, cur: cur("1"), seed: nil)
        XCTAssertEqual(q.map(\.id), ["1", "b", "a", "2", "3", "4"])
    }

    func testInsertIntoEmptyQueueSeedsWithCurrentSong() {
        let seed = entry("5")
        let out = QueueLogic.inserting(entry("x"), into: [], next: true, cur: cur("5"), seed: seed)
        XCTAssertEqual(out.map(\.id), ["5", "x"])
        // 재생 중인 곡도 없으면 그냥 끝에 붙는다
        XCTAssertEqual(QueueLogic.inserting(entry("x"), into: [], next: true, cur: cur(), seed: nil).map(\.id), ["x"])
    }

    func testInsertNextWithUnknownCurrentAppends() {
        let out = QueueLogic.inserting(entry("x"), into: queue, next: true, cur: cur("999"), seed: nil)
        XCTAssertEqual(out.map(\.id), ["1", "2", "3", "4", "x"])
    }

    func testApplyingOrderKeepsPastAndCurrentFirst() {
        func e(_ id: String) -> QueueEntry { QueueEntry(id: id, title: id) }
        let q = [e("a"), e("b"), e("c"), e("d"), e("e")]
        let cur = QueueLogic.Current(itemID: "b", storeID: nil)
        // 순서 변경 + 삭제(d 삭제): 지난 곡 a 는 그대로, 지금 곡 b 는 맨 앞
        XCTAssertEqual(QueueLogic.applying(order: ["b", "e", "c"], to: q, cur: cur)?.map(\.id), ["a", "b", "e", "c"])
        // 지금 곡이 빠진 순서가 와도 지금 곡은 유지된다
        XCTAssertEqual(QueueLogic.applying(order: ["e", "c"], to: q, cur: cur)?.map(\.id), ["a", "b", "e", "c"])
        // 모르는 ID 는 무시, 중복은 개수만큼만
        XCTAssertEqual(QueueLogic.applying(order: ["b", "x", "c", "c"], to: q, cur: cur)?.map(\.id), ["a", "b", "c"])
        // 지금 곡이 기록에 없으면 nil
        XCTAssertNil(QueueLogic.applying(order: ["a"], to: q, cur: QueueLogic.Current(itemID: "zz", storeID: nil)))
    }

    func testInsertNextAfterStreamingCurrentFoundByStoreID() {
        // 스트리밍 곡을 재생 중이면 대기열 항목은 "store:ID" — 곡 ID 로 지금 곡을 찾아 바로 뒤에 넣어야 한다
        func e(_ id: String) -> QueueEntry { QueueEntry(id: id, title: id) }
        let q = [e("store:1"), e("store:2"), e("store:3")]
        let cur = QueueLogic.Current(itemID: "0", storeID: "1")
        let out = QueueLogic.inserting(e("77"), into: q, next: true, cur: cur, seed: nil)
        XCTAssertEqual(out.map(\.id), ["store:1", "77", "store:2", "store:3"])
        // 곡 ID 를 모르면(예전 동작) 끝에 붙는다 — 회귀 확인용
        let unknown = QueueLogic.Current(itemID: "0", storeID: nil)
        XCTAssertEqual(QueueLogic.inserting(e("77"), into: q, next: true, cur: unknown, seed: nil).map(\.id),
                       ["store:1", "store:2", "store:3", "77"])
    }

    func testQueueEntryDecodesWithoutStoreIDForOlderBuilds() throws {
        // 곡 ID(storeID) 필드가 없는 예전 빌드의 대기열 항목도 읽혀야 한다(두 기기 빌드가 달라도 호환)
        let old = Data(#"{"id":"123","title":"곡","artist":"가수"}"#.utf8)
        let e = try JSONDecoder().decode(QueueEntry.self, from: old)
        XCTAssertEqual(e.id, "123")
        XCTAssertNil(e.storeID)
        let withID = QueueEntry(id: "123", title: "곡", artist: nil, storeID: "999")
        let round = try JSONDecoder().decode(QueueEntry.self, from: JSONEncoder().encode(withID))
        XCTAssertEqual(round.storeID, "999")
    }
}
