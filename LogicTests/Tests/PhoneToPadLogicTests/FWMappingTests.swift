import XCTest
@testable import PhoneToPadLogic

/// FWPlayer 상태를 PhoneToPad 표시 구조로 바꾸는 규칙과, FWPlayer 프로토콜(타입 이름만 FW 접두사)의 호환을 확인한다.
final class FWMappingTests: XCTestCase {

    private func track(_ title: String, artist: String? = nil) -> FWRemoteTrack {
        FWRemoteTrack(id: "id-" + title, title: title, artist: artist)
    }

    private func state(playing: Bool = true, index: Int? = 0, tracks: [FWRemoteTrack]? = nil) -> FWPlaybackState {
        FWPlaybackState(deviceName: "iPad", isPlaying: playing, isLoading: false, currentTime: 12.5, duration: 200,
                        currentIndex: index, queue: tracks ?? [track("곡A", artist: "가수")])
    }

    func testSampleRateFromFormatText() throws {
        // 소수점 계산 오차를 허용한다
        XCTAssertEqual(try XCTUnwrap(FWMapping.sampleRate(fromFormat: "96 kHz · 24-bit · Stereo")), 96_000, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(FWMapping.sampleRate(fromFormat: "44.1 kHz")), 44_100, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(FWMapping.sampleRate(fromFormat: "176.4kHz DoP")), 176_400, accuracy: 0.01)
        XCTAssertNil(FWMapping.sampleRate(fromFormat: "DSD64"))
        XCTAssertNil(FWMapping.sampleRate(fromFormat: nil))
    }

    func testRepeatModesAreTranslatedBetweenTheTwoApps() {
        // FWPlayer: 0 끔 / 1 전체 / 2 한 곡  →  PhoneToPad: 0 끔 / 1 한 곡 / 2 전체
        XCTAssertEqual(FWMapping.phoneToPadRepeat(fromFW: 0), 0)
        XCTAssertEqual(FWMapping.phoneToPadRepeat(fromFW: 1), 2)
        XCTAssertEqual(FWMapping.phoneToPadRepeat(fromFW: 2), 1)
    }

    func testNowPlayingMappingCarriesTrackAndModes() throws {
        var s = state(tracks: [track("Intro", artist: "Quartet")])
        s.audioFormat = "96 kHz · 24-bit · Stereo"
        s.isShuffled = true
        s.repeatMode = 1
        s.volume = 0.5
        let np = try XCTUnwrap(FWMapping.nowPlaying(from: s, artwork: Data([1, 2, 3]), catalog: nil))
        XCTAssertEqual(np.title, "Intro")
        XCTAssertEqual(np.artist, "Quartet")
        XCTAssertTrue(np.isPlaying)
        XCTAssertEqual(np.shuffleMode, 1)
        XCTAssertEqual(np.repeatMode, 2)
        XCTAssertEqual(np.volume, 0.5)
        XCTAssertEqual(np.artworkJPEG, Data([1, 2, 3]))
        XCTAssertEqual(try XCTUnwrap(np.output?.sampleRate), 96_000, accuracy: 0.01)
        XCTAssertEqual(np.output?.portType, "FWPlayer")
        // 음원 형식 줄은 'USB DAC 아님' 같은 오해를 부르는 문구 없이 FWPlayer 가 알려 준 값으로 표시된다
        XCTAssertEqual(np.outputLines, ["음원 형식(FWPlayer가 알려 준 값): 96 kHz · 24-bit · Stereo"])
    }

    func testNoCurrentTrackGivesNoNowPlaying() {
        XCTAssertNil(FWMapping.nowPlaying(from: state(index: nil), artwork: nil, catalog: nil))
        XCTAssertNil(FWMapping.nowPlaying(from: state(index: 5), artwork: nil, catalog: nil))
        XCTAssertNil(FWMapping.position(from: state(index: nil)))
    }

    func testPositionUsesLongestKnownDuration() throws {
        var t = track("A"); t.duration = 300
        var s = state(tracks: [t]); s.duration = 0
        let p = try XCTUnwrap(FWMapping.position(from: s))
        XCTAssertEqual(p.duration, 300)
        XCTAssertEqual(p.elapsed, 12.5)
        XCTAssertTrue(p.isPlaying)
    }

    func testFileNamesAndFolderTracks() {
        XCTAssertEqual(FWMapping.displayName(forFile: "01 Intro.flac"), "01 Intro")
        XCTAssertEqual(FWMapping.displayName(forFile: "Track.Name.v2.wav"), "Track.Name.v2")
        XCTAssertEqual(FWMapping.displayName(forFile: "noext"), "noext")
        XCTAssertEqual(FWMapping.displayName(forFile: ".hidden"), ".hidden")
        XCTAssertEqual(FWMapping.displayName(forFile: "Mr. Jones live"), "Mr. Jones live")   // 공백이 든 '확장자'는 이름의 일부

        let listing = FWRemoteListing(sourceID: "src", path: "/a", items: [
            FWRemoteFileItem(path: "/a/sub", name: "sub", kind: .directory, size: nil),
            FWRemoteFileItem(path: "/a/1.flac", name: "1.flac", kind: .audio, size: 10),
            FWRemoteFileItem(path: "/a/2.dsf", name: "2.dsf", kind: .audio, size: 20),
        ], error: nil)
        let tracks = FWMapping.audioTracks(in: listing)
        XCTAssertEqual(tracks.map(\.path), ["/a/1.flac", "/a/2.dsf"])
        XCTAssertEqual(tracks.map(\.title), ["1", "2"])
        XCTAssertTrue(tracks.allSatisfy { $0.sourceID == "src" })
    }

    func testCurrentTrackCanBeRequeuedOnlyWhenSourceAndPathAreKnown() {
        var t = track("A")
        XCTAssertNil(FWMapping.queueTrack(from: t))
        t.sourceID = "s"; t.path = "/p.flac"
        XCTAssertEqual(FWMapping.queueTrack(from: t), FWRemoteQueueTrack(sourceID: "s", path: "/p.flac", title: "A"))
    }

    // MARK: 프로토콜 호환

    func testCommandsEncodeWithFWPlayersCaseNames() throws {
        // 타입 이름은 JSON 에 들어가지 않고 케이스·필드 이름만 쓰인다 — FWPlayer 와 같은 모양이어야 한다
        let data = try JSONEncoder().encode(FWRemoteMessage.command(.authenticate(pin: "1234")))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"command\""), json)
        XCTAssertTrue(json.contains("\"authenticate\""), json)
        XCTAssertTrue(json.contains("\"pin\":\"1234\""), json)
        XCTAssertFalse(json.contains("FW"), json)

        let seek = try JSONEncoder().encode(FWRemoteMessage.command(.seek(time: 3)))
        XCTAssertTrue(String(decoding: seek, as: UTF8.self).contains("\"seek\""))
    }

    func testStateRoundTripAndOlderPlayersWithoutNewFields() throws {
        let s = state()
        let data = try JSONEncoder().encode(FWRemoteMessage.state(s))
        guard case .state(let back) = try JSONDecoder().decode(FWRemoteMessage.self, from: data) else {
            return XCTFail("state 로 읽히지 않음")
        }
        XCTAssertEqual(back, s)

        // 예전 플레이어가 나중에 생긴 필드를 안 보내도 읽혀야 한다
        let minimal = Data("""
        {"deviceName":"iPad","isPlaying":false,"isLoading":false,"currentTime":0,"duration":0,"queue":[]}
        """.utf8)
        let old = try JSONDecoder().decode(FWPlaybackState.self, from: minimal)
        XCTAssertEqual(old.protocolVersion, 0)
        XCTAssertEqual(old.volume, 1.0)
        XCTAssertTrue(old.history.isEmpty)
        XCTAssertFalse(old.isShuffled)
    }

    func testServiceTypeAndVersionMatchFWPlayer() {
        XCTAssertEqual(fwRemoteServiceType, "_fwplayer._tcp")
        XCTAssertEqual(fwRemoteProtocolVersion, 13)
    }
}
