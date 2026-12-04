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
}
