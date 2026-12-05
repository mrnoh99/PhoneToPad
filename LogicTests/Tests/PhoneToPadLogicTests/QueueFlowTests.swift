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

    func testKeepingQueuePutsNewSongFirstAndPushesTheRestBack() {
        let existing = [e("A"), e("B"), e("C"), e("D")]
        // 듣던 곡 B 는 끝나지 않았으므로 새 곡 X 바로 다음에 다시 이어지고, 기존 대기열(C, D)이 그 뒤로 한 칸 밀린다
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: cur("B"))), ["X", "B", "C", "D"])
        // 지금 곡이 마지막이어도 듣던 곡은 새 곡 뒤에 남는다
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: cur("D"))), ["X", "D"])
        // 기록에 지금 곡이 없으면 새 곡만
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: cur("zz"))), ["X"])
    }

    func testKeepingQueueFindsStreamingCurrentByStoreID() {
        let existing = [e("store:1"), e("store:2"), e("store:3")]
        let current = QueueLogic.Current(itemID: "0", storeID: "1")
        XCTAssertEqual(ids(QueueLogic.keepingQueue(new: [e("X")], existing: existing, cur: current)),
                       ["X", "store:1", "store:2", "store:3"])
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

        // C 를 듣는 중에 다른 곡 X 를 탭 → X 가 맨 앞, 듣던 C(끝나지 않음)와 기존 대기열(D)이 뒤로 밀려 이어진다
        queue = QueueLogic.keepingQueue(new: [e("X")], existing: queue, cur: cur("C"))
        XCTAssertEqual(ids(queue), ["X", "C", "D"])
        // C 는 대기열에 남으므로 '재생한 곡'에는 넣지 않는다(플레이어가 lastNow 를 비운다)
        last = nil
        history = QueueLogic.pushingHistory(history, last: last, new: e("X"))
        last = e("X")
        XCTAssertEqual(ids(history), ["A", "B"])

        // X 를 듣다가 이전 곡 → 가장 최근에 들은 B 로 돌아가고, X, C, D 가 그 뒤에 이어진다
        let back = try XCTUnwrap(QueueLogic.steppingBack(history: history, queue: queue, cur: cur("X")))
        XCTAssertEqual(ids(back.entries), ["B", "X", "C", "D"])
        XCTAssertEqual(ids(back.history), ["A"])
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

    // MARK: 재생한 곡에서 '여기부터 재생'

    func testReplayFromHistoryMovesThoseSongsToTheFrontOfTheQueue() {
        // 재생한 곡 [A, B, C], 지금 X(끝나지 않음), 대기열 [X, D]
        let history = [e("A"), e("B"), e("C")]
        let queue = [e("X"), e("D")]
        // 재생한 곡 B 에서 '여기부터 재생' → B, C 가 대기열 맨 앞으로, 듣던 X 와 D 는 그 뒤로 밀린다
        let moved = Array(history[1...])
        let newQueue = QueueLogic.keepingQueue(new: moved, existing: queue, cur: cur("X"))
        XCTAssertEqual(ids(newQueue), ["B", "C", "X", "D"])
        // 재생한 곡 목록에서는 B, C 가 빠진다
        XCTAssertEqual(ids(QueueLogic.trimmingHistory(history, from: 1, firstID: "B")), ["A"])
    }

    func testTrimmingHistoryIgnoresMismatchedRequests() {
        let history = [e("A"), e("B"), e("C")]
        // 화면과 플레이어의 목록이 어긋나(번호의 곡이 다름) 있으면 자르지 않는다
        XCTAssertEqual(ids(QueueLogic.trimmingHistory(history, from: 1, firstID: "zz")), ["A", "B", "C"])
        // 범위를 벗어난 번호도 그대로
        XCTAssertEqual(ids(QueueLogic.trimmingHistory(history, from: 9, firstID: "A")), ["A", "B", "C"])
        XCTAssertEqual(ids(QueueLogic.trimmingHistory(history, from: -1, firstID: "A")), ["A", "B", "C"])
        // 맨 앞 곡부터면 목록이 비는 것이 맞다
        XCTAssertEqual(ids(QueueLogic.trimmingHistory(history, from: 0, firstID: "A")), [])
    }
}
