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
        XCTAssertEqual(RemoteCommand.setQueueOrder.rawValue, "setQueueOrder")
        XCTAssertEqual(RemoteCommand.clearQueue.rawValue, "clearQueue")
        XCTAssertEqual(RemoteCommand.saveQueue.rawValue, "saveQueue")
        XCTAssertEqual(RemoteCommand.suspendKeepAlive.rawValue, "suspendKeepAlive")
    }

    /// 외장하드 재생 중 무음 오디오를 끄라는 명령이 값과 함께 오간다(선택 필드라 옛 빌드와도 호환).
    func testSuspendKeepAliveRoundTrip() throws {
        let on = try roundTrip(CommandMessage(command: .suspendKeepAlive, suspend: true))
        XCTAssertEqual(on.command, .suspendKeepAlive)
        XCTAssertEqual(on.suspend, true)
        let none = try roundTrip(CommandMessage(command: .play))
        XCTAssertNil(none.suspend)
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
        XCTAssertEqual(LibraryCategory.browsable.map(\.label),
                       ["플레이리스트", "앨범", "아티스트", "곡", "장르", "작곡가", "다운로드됨"])
        for c in LibraryCategory.allCases {
            XCTAssertEqual(try roundTrip(LibraryRequest(category: c)).category, c)
        }
        // 와이어 값 고정(두 기기 빌드 호환)
        XCTAssertEqual(LibraryCategory.songLibrary.rawValue, "songLibrary")
        XCTAssertEqual(LibraryCategory.albumLibrary.rawValue, "albumLibrary")
        XCTAssertEqual(LibraryCategory.artistLibrary.rawValue, "artistLibrary")
        XCTAssertEqual(LibraryCategory.genreLibrary.rawValue, "genreLibrary")
        XCTAssertEqual(LibraryCategory.composerLibrary.rawValue, "composerLibrary")
        XCTAssertEqual(LibraryCategory.downloadedLibrary.rawValue, "downloadedLibrary")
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

    func testLibrarySortOptionsAndLabels() {
        XCTAssertEqual(LibrarySort.options(for: .albumLibrary), [.title, .artist, .recent])
        XCTAssertEqual(LibrarySort.options(for: .songLibrary), [.title, .artist, .recent])
        XCTAssertEqual(LibrarySort.options(for: .artistLibrary), [.title, .recent])
        XCTAssertEqual(LibrarySort.options(for: .downloadedLibrary), [.title, .artist, .recent])
        XCTAssertTrue(LibrarySort.options(for: .genreLibrary).isEmpty)       // 장르·작곡가는 이름순만
        XCTAssertTrue(LibrarySort.options(for: .composerLibrary).isEmpty)
        XCTAssertTrue(LibrarySort.options(for: .playlists).isEmpty)      // 플레이리스트는 폴더 구조라 정렬 없음
        XCTAssertEqual(LibrarySort.title.label(for: .artistLibrary), "이름")
        XCTAssertEqual(LibrarySort.title.label(for: .genreLibrary), "이름")
        XCTAssertEqual(LibrarySort.title.label(for: .albumLibrary), "제목")
        XCTAssertEqual(LibrarySort.recent.label(for: .songLibrary), "최근 추가")
    }

    func testBrowseRequestNormalizesDefaultSort() throws {
        // 기본(제목) 정렬은 nil — 캐시 키·디스크 캐시와 이전 빌드 요청과 같아야 한다
        XCTAssertEqual(LibraryRequest.browse(.songLibrary), LibraryRequest(category: .songLibrary))
        XCTAssertEqual(LibraryRequest.browse(.songLibrary, sort: .title).sort, nil)
        XCTAssertNotEqual(LibraryRequest.browse(.songLibrary, sort: .recent), LibraryRequest.browse(.songLibrary))
        XCTAssertEqual(try roundTrip(LibraryRequest.browse(.albumLibrary, sort: .artist)).sort, .artist)
    }

    func testSortFieldIsBackwardCompatible() throws {
        // 이전 빌드가 보낸 요청(정렬 필드 없음)도 해석돼야 한다
        let old = #"{"category":"songLibrary"}"#
        XCTAssertNil(try JSONDecoder().decode(LibraryRequest.self, from: Data(old.utf8)).sort)
        let play = #"{"category":"songLibrary","collectionID":"all","itemID":"1"}"#
        XCTAssertNil(try JSONDecoder().decode(PlayLibraryRequest.self, from: Data(play.utf8)).sort)
        let withSort = PlayLibraryRequest(category: .songLibrary, collectionID: "all", itemID: "1", sort: .recent)
        XCTAssertEqual(try roundTrip(withSort).sort, .recent)
    }

    func testDetailSortOptions() throws {
        XCTAssertEqual(LibrarySort.detailOptions, [.title, .artist, .recent, .reversed])
        XCTAssertEqual(LibrarySort.reversed.label(for: .playlists), "역순")
        XCTAssertEqual(LibrarySort.reversed.rawValue, "reversed")
        // 상세 요청: 정렬이 없으면 원래 순서(nil)로, 이전 빌드 요청과 같다
        let req = LibraryRequest(category: .playlists, collectionID: "9", sort: .recent)
        XCTAssertEqual(try roundTrip(req).sort, .recent)
        XCTAssertNil(LibraryRequest(category: .playlists, collectionID: "9").sort)
    }

    func testRequestLimitIsOptionalAndPartOfTheKey() throws {
        let home = LibraryRequest.browse(.albumLibrary, sort: .recent, limit: 20)
        XCTAssertEqual(home.limit, 20)
        // 개수 제한이 있는 요청은 전체 요청과 다른 캐시 키여야 한다(홈 그리드가 전체 목록 캐시를 덮어쓰지 않도록)
        XCTAssertNotEqual(home, LibraryRequest.browse(.albumLibrary, sort: .recent))
        XCTAssertEqual(try roundTrip(home), home)
        // 이전 빌드의 요청(limit 없음)도 해석
        let old = #"{"category":"albumLibrary","sort":"recent"}"#
        XCTAssertNil(try JSONDecoder().decode(LibraryRequest.self, from: Data(old.utf8)).limit)
    }

    func testHomeRecentRequestIsStable() throws {
        // 홈 '최근 추가' 요청은 디스크 캐시 키로도 쓰이므로 값이 바뀌면 안 된다
        XCTAssertEqual(LibraryRequest.homeRecent.category, .albumLibrary)
        XCTAssertEqual(LibraryRequest.homeRecent.sort, .recent)
        XCTAssertEqual(LibraryRequest.homeRecent.limit, 20)
        XCTAssertEqual(LibraryRequest.homeRecent, LibraryRequest.browse(.albumLibrary, sort: .recent, limit: 20))
        XCTAssertEqual(try roundTrip(LibraryRequest.homeRecent), LibraryRequest.homeRecent)
    }

    func testPlaceholderTitleDetection() {
        // 시스템이 곡을 불러오는 동안 넣는 임시 제목은 카탈로그 검색·아트 고정 대상이 아니다
        for t in ["로드 중…", "로드 중...", "Loading…", "loading", " 로드 중… "] {
            XCTAssertTrue(PlaceholderTitle.isPlaceholder(t), t)
        }
        // 실제 곡 제목은 해당하지 않는다(가수 Lorde 의 곡 등 포함)
        for t in ["Royals", "Lorde", "Loading Zone", "로드", "로드 투 헬"] {
            XCTAssertFalse(PlaceholderTitle.isPlaceholder(t), t)
        }
    }
}
