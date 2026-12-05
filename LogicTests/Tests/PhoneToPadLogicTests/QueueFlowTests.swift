import XCTest
@testable import PhoneToPadLogic

/// 대기열·재생 흐름 규칙의 시나리오 테스트 — 화면 없이 '곡이 바뀐다 → 재생한 곡이 쌓인다 → 이전 곡 → 탭 재생 → 편집 적용'을
/// 순서대로 따라가며 확인한다(실기기에서 반복해서 눌러 보던 흐름).
final class QueueFlowTests: XCTestCase {
    private func e(_ id: String) -> QueueEntry { QueueEntry(id: id, title: id) }
    private func cur(_ id: String) -> QueueLogic.Current { QueueLogic.Current(itemID: id, storeID: nil) }
    private func ids(_ list: [QueueEntry]) -> [String] { list.map(\.id) }

    // MARK: 재생한 곡

    func testHistoryRecordsEachTrackChangeInOrder() {
        // 같은 곡 정보가 여러 번 와도(진행 갱신) 곡이 바뀔 때만 한 번씩 쌓인다
        var history: [QueueEntry] = []
        var last: QueueEntry?
        for id in ["A", "A", "B", "C", "C"] {
            let now = e(id)
            history = QueueLogic.pushingHistory(history, last: last, new: now)
            last = now
        }
        XCTAssertEqual(ids(history), ["A", "B"])   // 지금 듣는 C 는 아직 '재생한 곡'이 아니다
    }

    func testHistoryDoesNotRepeatLastRecordedTrack() {
        // A → B → A 로 오가도 직전에 기록한 곡이 또 기록되지 않는 경우(같은 곡 연속)는 건너뛴다
        let h = QueueLogic.pushingHistory([e("A")], last: e("A"), new: e("B"))
        XCTAssertEqual(ids(h), ["A"])
    }

    func testHistoryKeepsOnlyNewestWhenOverCap() {
        var history: [QueueEntry] = []
        var last: QueueEntry?
        for i in 0..<10 {
            let now = e("t\(i)")
            history = QueueLogic.pushingHistory(history, last: last, new: now, cap: 3)
            last = now
        }
        XCTAssertEqual(ids(history), ["t6", "t7", "t8"])   // 마지막으로 끝난 곡 3개
    }

    // MARK: 이전 곡

    func testStepBackWalksBackThroughHistoryAndKeepsTheQueue() throws {
        // 재생한 곡 [A, B], 지금 C, 대기열 [A, B, C, D]
        let first = try XCTUnwrap(QueueLogic.steppingBack(history: [e("A"), e("B")],
                                                          queue: [e("A"), e("B"), e("C"), e("D")], cur: cur("C")))
        XCTAssertEqual(ids(first.entries), ["B", "C", "D"])   // 되돌아간 곡 + 방금 떠난 곡부터의 기존 대기열
        XCTAssertEqual(ids(first.history), ["A"])
        // 한 번 더: 지금 B, 대기열은 방금 만든 큐
        let second = try XCTUnwrap(QueueLogic.steppingBack(history: first.history, queue: first.entries, cur: cur("B")))
        XCTAssertEqual(ids(second.entries), ["A", "B", "C", "D"])
        XCTAssertEqual(ids(second.history), [])
        // 더 이상 거슬러 갈 곳이 없다
        XCTAssertNil(QueueLogic.steppingBack(history: second.history, queue: second.entries, cur: cur("A")))
    }

    func testStepBackWithUnknownCurrentStillPlaysPreviousOnly() throws {
        let r = try XCTUnwrap(QueueLogic.steppingBack(history: [e("A")], queue: [], cur: cur("zz")))
        XCTAssertEqual(ids(r.entries), ["A"])
    }

    // MARK: 곡 탭 재생(대기열 유지)

    func testKeepingQueuePutsNewSongFirstAndKeepsWhatFollowsTheCurrent() {
        let existing = [e("A"), e("B"), e("C"), e("D")]
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: cur("B"))), ["X", "C", "D"])
        // 지금 곡이 마지막이면 이어질 곡이 없다
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: cur("D"))), ["X"])
        // 기록에 지금 곡이 없으면 새 곡만
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: cur("zz"))), ["X"])
    }

    func testKeepingQueueFindsStreamingCurrentByStoreID() {
        let existing = [e("store:1"), e("store:2"), e("store:3")]
        let current = QueueLogic.Current(itemID: "0", storeID: "1")
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: current)), ["X", "store:2", "store:3"])
    }

    // MARK: 편집 적용

    func testEntriesAfterAnchor() {
        let q = [e("A"), e("B"), e("C")]
        XCTAssertEqual(ids(QueueLogic.entriesAfter(anchor: "A", in: q) ?? []), ["B", "C"])
        XCTAssertEqual(QueueLogic.entriesAfter(anchor: "C", in: q)?.count, 0)   // 남은 곡 없음 → 재생을 멈춰야 한다
        XCTAssertNil(QueueLogic.entriesAfter(anchor: "zz", in: q))
    }

    func testClearAllLeavesOnlyCurrentAndStopsAtTheBoundary() throws {
        // 지금 A, 대기열 [A, B, C] 에서 모두 지우기 = 순서 [A] 로 편집
        let edited = try XCTUnwrap(QueueLogic.applying(order: ["A"], to: [e("A"), e("B"), e("C")], cur: cur("A")))
        XCTAssertEqual(ids(edited), ["A"])
        // 곡이 넘어갈 때 이어질 곡이 없으므로(빈 배열) 멈춘다
        XCTAssertEqual(QueueLogic.entriesAfter(anchor: "A", in: edited)?.isEmpty, true)
    }

    // MARK: 처음부터 끝까지 이어 보는 시나리오

    func testListeningScenarioTapThenBackThroughHistory() throws {
        // 앨범 [A, B, C, D] 재생: A → B → C 로 넘어간다
        var queue = [e("A"), e("B"), e("C"), e("D")]
        var history: [QueueEntry] = []
        var last: QueueEntry?
        for id in ["A", "B", "C"] {
            let now = e(id)
            history = QueueLogic.pushingHistory(history, last: last, new: now)
            last = now
        }
        XCTAssertEqual(ids(history), ["A", "B"])

        // C 를 듣는 중에 다른 곡 X 를 탭 → X 가 맨 앞, 기존 대기열(D)은 뒤에 유지
        queue = QueueLogic.keepingQueue(new: [e("X")], existing: queue, cur: cur("C"))
        XCTAssertEqual(ids(queue), ["X", "D"])
        // 곡이 C → X 로 바뀐다: C 가 재생한 곡에 쌓인다
        history = QueueLogic.pushingHistory(history, last: last, new: e("X"))
        last = e("X")
        XCTAssertEqual(ids(history), ["A", "B", "C"])

        // X 를 듣다가 이전 곡 → 가장 최근에 들은 C 로 돌아가고, X 와 D 가 그 뒤에 이어진다
        let back = try XCTUnwrap(QueueLogic.steppingBack(history: history, queue: queue, cur: cur("X")))
        XCTAssertEqual(ids(back.entries), ["C", "X", "D"])
        XCTAssertEqual(ids(back.history), ["A", "B"])
    }

    // MARK: 저장

    func testHistoryStoreRoundTripAndCap() throws {
        let suite = "queue-history-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(QueueHistoryStore.load(from: defaults), [])

        let list = (0..<350).map { QueueEntry(id: "t\($0)", title: "곡 \($0)", artist: "가수", storeID: nil) }
        QueueHistoryStore.save(list, to: defaults)
        let loaded = QueueHistoryStore.load(from: defaults)
        XCTAssertEqual(loaded.count, QueueLogic.historyCap)
        XCTAssertEqual(loaded.first?.id, "t50")     // 가장 오래된 50곡이 잘려 나간다
        XCTAssertEqual(loaded.last?.id, "t349")
        XCTAssertEqual(loaded.last?.artist, "가수")

        // 비우면 저장된 값도 지워진다(모두 지우기)
        QueueHistoryStore.save([], to: defaults)
        XCTAssertEqual(QueueHistoryStore.load(from: defaults), [])
        XCTAssertNil(defaults.data(forKey: QueueHistoryStore.key))
    }

    // MARK: 플레이리스트로 저장

    func testPlaylistEntriesAreHistoryThenUpcoming() {
        let queue = [e("A"), e("B"), e("C"), e("D")]
        let history = [e("x"), e("y")]
        // 지금 C: 지금 곡부터 남은 대기열 [C, D] (이미 들은 A, B 는 재생한 곡 목록 쪽에 있다)
        XCTAssertEqual(ids(QueueLogic.playlistEntries(history: history, queue: queue, cur: cur("C"), includeHistory: true)),
                       ["x", "y", "C", "D"])
        XCTAssertEqual(ids(QueueLogic.playlistEntries(history: history, queue: queue, cur: cur("C"), includeHistory: false)),
                       ["C", "D"])
        // 지금 곡이 큐에 없으면 대기열은 비고(낡은 큐를 저장하지 않는다) 재생한 곡만 남는다
        XCTAssertEqual(ids(QueueLogic.playlistEntries(history: history, queue: queue, cur: cur("zz"), includeHistory: true)),
                       ["x", "y"])
        XCTAssertTrue(QueueLogic.playlistEntries(history: history, queue: queue, cur: cur("zz"), includeHistory: false).isEmpty)
    }

    func testPlaylistNaming() {
        let utc = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(PlaylistNaming.defaultName(for: Date(timeIntervalSince1970: 0), timeZone: utc), "대기열 1970-01-01 00:00")
        XCTAssertEqual(PlaylistNaming.sanitized("  내 대기열  ", fallback: "기본"), "내 대기열")
        XCTAssertEqual(PlaylistNaming.sanitized("   ", fallback: "기본"), "기본")
        XCTAssertEqual(PlaylistNaming.sanitized(String(repeating: "가", count: 200), fallback: "기본").count, PlaylistNaming.maxLength)
    }
}
