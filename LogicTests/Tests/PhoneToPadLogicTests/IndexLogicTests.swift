import XCTest
@testable import PhoneToPadLogic

final class IndexLogicTests: XCTestCase {
    func testHangulInitials() {
        XCTAssertEqual(IndexLogic.initial(of: "가나다"), "ㄱ")
        XCTAssertEqual(IndexLogic.initial(of: "까치"), "ㄱ")      // 쌍자음은 합친다
        XCTAssertEqual(IndexLogic.initial(of: "나비"), "ㄴ")
        XCTAssertEqual(IndexLogic.initial(of: "뽀로로"), "ㅂ")
        XCTAssertEqual(IndexLogic.initial(of: "싸이"), "ㅅ")
        XCTAssertEqual(IndexLogic.initial(of: "짜장"), "ㅈ")
        XCTAssertEqual(IndexLogic.initial(of: "힣"), "ㅎ")
        XCTAssertEqual(IndexLogic.initial(of: "ㄲ노래"), "ㄱ")    // 자모로 시작하는 제목
    }

    func testLatinAndOthers() {
        XCTAssertEqual(IndexLogic.initial(of: "apple"), "A")
        XCTAssertEqual(IndexLogic.initial(of: "Think for Yourself"), "T")
        XCTAssertEqual(IndexLogic.initial(of: "Éclair"), "E")      // 악센트 제거
        XCTAssertEqual(IndexLogic.initial(of: "123 Go"), "#")
        XCTAssertEqual(IndexLogic.initial(of: "(Intro)"), "#")
        XCTAssertEqual(IndexLogic.initial(of: ""), "#")
        XCTAssertEqual(IndexLogic.initial(of: "   "), "#")
        XCTAssertEqual(IndexLogic.initial(of: "  Zed"), "Z")       // 앞 공백 무시
    }

    func testSectionsKeepFirstAppearanceOrderAndIgnoreRepeats() {
        let titles = [("1", "Apple"), ("2", "Alpha"), ("3", "Berry"), ("4", "가수"), ("5", "나무"), ("6", "Avocado")]
            .map { (id: $0.0, title: $0.1) }
        let s = IndexLogic.sections(titles: titles)
        XCTAssertEqual(s.map(\.letter), ["A", "B", "ㄱ", "ㄴ"])
        XCTAssertEqual(s.map(\.firstID), ["1", "3", "4", "5"])      // 뒤에 다시 나온 A(6)는 무시
    }

    func testSectionsOfEmptyList() {
        XCTAssertTrue(IndexLogic.sections(titles: []).isEmpty)
    }
}
