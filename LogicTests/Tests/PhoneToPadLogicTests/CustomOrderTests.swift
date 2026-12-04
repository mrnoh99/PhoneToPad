import XCTest
@testable import PhoneToPadLogic

final class CustomOrderTests: XCTestCase {
    private func apply(_ items: [String], _ order: [String]?) -> [String] {
        CustomOrder.apply(items, order: order, id: { $0 })
    }

    func testNoOrderKeepsOriginal() {
        XCTAssertEqual(apply(["a", "b", "c"], nil), ["a", "b", "c"])
        XCTAssertEqual(apply(["a", "b", "c"], []), ["a", "b", "c"])
    }

    func testFollowsSavedOrder() {
        XCTAssertEqual(apply(["a", "b", "c"], ["c", "a", "b"]), ["c", "a", "b"])
    }

    func testNewItemsGoLastInOriginalOrder() {
        XCTAssertEqual(apply(["a", "b", "x", "c", "y"], ["c", "a", "b"]), ["c", "a", "b", "x", "y"])
    }

    func testRemovedItemsAreIgnored() {
        XCTAssertEqual(apply(["a", "c"], ["c", "gone", "a"]), ["c", "a"])
    }

    func testDuplicateIDsDoNotCrashAndStayStable() {
        // 같은 곡이 플레이리스트에 두 번 있는 경우
        XCTAssertEqual(apply(["a", "b", "a"], ["b", "a"]), ["b", "a", "a"])
        XCTAssertEqual(apply(["a", "b"], ["a", "a", "b"]), ["a", "b"])
    }

    func testPruneRemovesMissingIDsKeepingOrder() {
        XCTAssertEqual(CustomOrder.prune(["c", "gone", "a", "b"], keeping: ["a", "b", "c"]), ["c", "a", "b"])
        XCTAssertEqual(CustomOrder.prune(["x"], keeping: ["a"]), [])
        XCTAssertEqual(CustomOrder.prune([], keeping: ["a"]), [])
    }
}
