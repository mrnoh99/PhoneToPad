import XCTest
@testable import PhoneToPadLogic

final class MessagesTests: XCTestCase {
    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    func testNowPlayingPacketRoundTripAndKind() throws {
        let np = NowPlayingMessage(title: "T", artist: "A", album: "B", isPlaying: true, volume: 0.5, artworkID: "abc123")
        let packet = Packet(nowPlaying: np)
        let back = try roundTrip(packet)
        XCTAssertEqual(back.nowPlaying, np)
        XCTAssertEqual(back.nowPlaying?.artworkID, "abc123")
        XCTAssertNil(back.nowPlaying?.artworkJPEG)
        XCTAssertEqual(packet.kind, "nowPlaying")
    }

    func testPacketKinds() {
        XCTAssertEqual(Packet(position: PlaybackPosition(elapsed: 1, duration: 2, isPlaying: true)).kind, "position")
        XCTAssertEqual(Packet(command: CommandMessage(command: .playPause)).kind, "cmd:playPause")
        XCTAssertEqual(Packet(ping: 1).kind, "ping")
        XCTAssertEqual(Packet(pong: 1).kind, "pong")
        XCTAssertEqual(Packet(artwork: ArtworkMessage(id: "x", jpeg: nil)).kind, "artwork")
        XCTAssertEqual(Packet().kind, "other")
    }

    /// 이전 빌드가 보낸 패킷(새 필드 없음)·미래 빌드의 알 수 없는 필드 모두 해석돼야 한다.
    func testBackwardAndForwardCompatibleDecoding() throws {
        let json = #"{"nowPlaying":{"title":"x","artist":"y","album":"z","isPlaying":false,"volume":0.2,"futureField":42}}"#
        let packet = try JSONDecoder().decode(Packet.self, from: Data(json.utf8))
        XCTAssertEqual(packet.nowPlaying?.title, "x")
        XCTAssertNil(packet.nowPlaying?.artworkID)
        XCTAssertNil(packet.nowPlaying?.output)
        XCTAssertNil(packet.ack)
    }

    func testCommandMessageFields() throws {
        let cmd = CommandMessage(command: .setVolume, volume: 0.25, quiet: true)
        let back = try roundTrip(cmd)
        XCTAssertEqual(back.command, .setVolume)
        XCTAssertEqual(back.volume, 0.25)
        XCTAssertEqual(back.quiet, true)
        // 와이어 값이 바뀌면 두 기기 빌드가 어긋나므로 문자열을 고정해 둔다.
        XCTAssertEqual(RemoteCommand.setVolume.rawValue, "setVolume")
        XCTAssertEqual(RemoteCommand.requestArtwork.rawValue, "requestArtwork")
    }

    func testPlayRequestKeepsOrderedIDs() throws {
        let req = PlayLibraryRequest(category: .playlists, collectionID: "9", itemID: "3",
                                     shuffle: false, orderedIDs: ["3", "1", "2"])
        XCTAssertEqual(try roundTrip(req), req)
    }

    func testQualityTextMapping() {
        XCTAssertNil(CatalogInfo().qualityText)
        XCTAssertNil(CatalogInfo(audioVariants: []).qualityText)
        let info = CatalogInfo(audioVariants: ["lossless", "highResolutionLossless", "dolbyAtmos", "lossless"])
        XCTAssertEqual(info.qualityText, "무손실 · 하이레스 무손실 · Dolby Atmos")
        XCTAssertEqual(CatalogInfo(audioVariants: ["lossyStereo"]).qualityText, "AAC")
    }

    func testAudioOutputInfoFormatting() {
        XCTAssertEqual(AudioOutputInfo(sampleRate: 44100).rateText, "44.1 kHz")
        XCTAssertEqual(AudioOutputInfo(sampleRate: 48000).rateText, "48 kHz")
        XCTAssertEqual(AudioOutputInfo(sampleRate: 96000).rateText, "96 kHz")
        XCTAssertNil(AudioOutputInfo(sampleRate: nil).rateText)
        XCTAssertEqual(AudioOutputInfo(portName: "USB DAC", sampleRate: 48000).summary, "USB DAC · 48 kHz")
        XCTAssertTrue(AudioOutputInfo(portType: "USBAudio").isUSB)
        XCTAssertFalse(AudioOutputInfo(portType: "Speaker").isUSB)
    }

    func testLibraryCategories() throws {
        XCTAssertEqual(LibraryCategory.browsable.map(\.label), ["플레이리스트", "앨범", "아티스트", "곡"])
        for c in LibraryCategory.allCases {
            XCTAssertEqual(try roundTrip(LibraryRequest(category: c)).category, c)
        }
        // 와이어 값 고정(두 기기 빌드 호환)
        XCTAssertEqual(LibraryCategory.songLibrary.rawValue, "songLibrary")
        XCTAssertEqual(LibraryCategory.albumLibrary.rawValue, "albumLibrary")
        XCTAssertEqual(LibraryCategory.artistLibrary.rawValue, "artistLibrary")
    }

    func testQualityHintOnlyWhenHiResButLowRate() {
        XCTAssertNil(AudioQualityHint.message(variants: nil, sampleRate: 44100))
        XCTAssertNil(AudioQualityHint.message(variants: ["lossless"], sampleRate: 44100))
        XCTAssertNil(AudioQualityHint.message(variants: ["highResolutionLossless"], sampleRate: 96000))
        XCTAssertNil(AudioQualityHint.message(variants: ["highResolutionLossless"], sampleRate: nil))
        let hint = AudioQualityHint.message(variants: ["lossless", "highResolutionLossless"], sampleRate: 44100)
        XCTAssertNotNil(hint)
        XCTAssertTrue(hint?.contains("44.1 kHz") == true)
    }

    func testOutputLines() {
        var np = NowPlayingMessage(title: "T", artist: "A", album: "B", isPlaying: true, volume: 0.5)
        XCTAssertTrue(np.outputLines.isEmpty)                 // 표시할 정보가 없으면 안내문도 없다
        np.output = AudioOutputInfo(portName: "USB DAC", portType: "USBAudio", sampleRate: 96000)
        XCTAssertEqual(np.outputLines.count, 2)               // 출력 + 면책 문구
        XCTAssertTrue(np.outputLines[0].contains("96 kHz"))
        np.catalog = CatalogInfo(audioVariants: ["lossless"])
        XCTAssertEqual(np.outputLines.count, 3)               // + 제공 음질
        np.catalog = CatalogInfo(audioVariants: ["highResolutionLossless"])
        np.output = AudioOutputInfo(portType: "USBAudio", sampleRate: 48000)
        XCTAssertEqual(np.outputLines.count, 4)               // + 불일치 안내
    }
}
