import XCTest
@testable import PhoneToPadLogic

final class LANFrameCodecTests: XCTestCase {
    private let codec = LANFrameCodec(code: "1234")

    private func body(of frame: Data) -> Data { Data(frame.dropFirst(4)) }

    func testRoundTrip() throws {
        let payload = Data("안녕 PhoneToPad".utf8)
        let frame = try XCTUnwrap(codec.encode(tag: LANFrameCodec.tagData, payload: payload))
        XCTAssertEqual(LANFrameCodec.length(fromHeader: frame.prefix(4)), frame.count - 4)
        let decoded = try XCTUnwrap(codec.decode(body: body(of: frame)))
        XCTAssertEqual(decoded.tag, LANFrameCodec.tagData)
        XCTAssertEqual(decoded.payload, payload)
    }

    func testHelloTagAndEmptyPayload() throws {
        let frame = try XCTUnwrap(codec.encode(tag: LANFrameCodec.tagHello, payload: Data()))
        let decoded = try XCTUnwrap(codec.decode(body: body(of: frame)))
        XCTAssertEqual(decoded.tag, LANFrameCodec.tagHello)
        XCTAssertTrue(decoded.payload.isEmpty)
    }

    func testWrongPINCannotDecode() throws {
        let frame = try XCTUnwrap(codec.encode(tag: LANFrameCodec.tagData, payload: Data("secret".utf8)))
        XCTAssertNil(LANFrameCodec(code: "9999").decode(body: body(of: frame)))
    }

    func testTamperedFrameIsRejected() throws {
        let frame = try XCTUnwrap(codec.encode(tag: LANFrameCodec.tagData, payload: Data("secret".utf8)))
        var tampered = body(of: frame)
        tampered[tampered.count - 1] ^= 0x01
        XCTAssertNil(codec.decode(body: tampered))
    }

    func testTokenMatchesOnlySamePIN() {
        XCTAssertEqual(codec.token, LANFrameCodec(code: "1234").token)
        XCTAssertEqual(codec.token, LANFrameCodec(code: " 1234 ").token)   // 앞뒤 공백은 무시
        XCTAssertNotEqual(codec.token, LANFrameCodec(code: "1235").token)
        XCTAssertEqual(codec.token.count, 12)
    }

    func testEachFrameUsesFreshNonce() throws {
        let a = try XCTUnwrap(codec.encode(tag: LANFrameCodec.tagData, payload: Data("same".utf8)))
        let b = try XCTUnwrap(codec.encode(tag: LANFrameCodec.tagData, payload: Data("same".utf8)))
        XCTAssertNotEqual(a, b)
    }

    func testMalformedInputIsRejected() {
        XCTAssertNil(codec.decode(body: Data(count: 10)))
        XCTAssertNil(LANFrameCodec.length(fromHeader: Data([0, 0, 0, 0])))
        XCTAssertNil(LANFrameCodec.length(fromHeader: Data([0xFF, 0xFF, 0xFF, 0xFF])))
        XCTAssertNil(LANFrameCodec.length(fromHeader: Data([0, 0, 1])))
        XCTAssertEqual(LANFrameCodec.length(fromHeader: Data([0, 0, 0, 100])), 100)
    }
}
