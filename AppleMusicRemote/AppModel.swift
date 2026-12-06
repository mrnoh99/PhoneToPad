import SwiftUI
import Combine
import UIKit
import CoreImage
import MediaPlayer
import AVFoundation
import CryptoKit

enum DeviceRole: String {
    case unset      // 아직 역할 미선택
    case player     // 이 기기에서 음악 재생 (아이패드)
    case remote     // 리모컨 (아이폰)
}

/// 리모컨 화면의 탭
enum RemoteTab: String, Hashable {
    case home
    case new        // 새로운 음악
    case library    // 보관함
    case search
    /// Marantz SACD 30n 리모컨 (SACD30nKit)
    case sacd
}

/// 재생·제어 대상 앱 (아이패드 플레이어 측)
enum MusicAppSource: String, CaseIterable {
    case music
    case classical

    var label: String {
        switch self {
        case .music: return "Music"
        case .classical: return "Classical"
        }
    }

    /// 앱 실행에 시도할 URL 후보 (앞에서부터 canOpenURL 확인)
    var candidateURLs: [URL] {
        switch self {
        case .music:
            return ["music://", "musics://"].compactMap { URL(string: $0) }
        case .classical:
            return ["classical://", "music-classical://"].compactMap { URL(string: $0) }
        }
    }
}

/// 앱 전역 상태 + 네트워크/음악/볼륨 컨트롤러를 연결한다.
final class AppModel: ObservableObject {

    @Published var role: DeviceRole {
        didSet { UserDefaults.standard.set(role.rawValue, forKey: "role") }
    }
    /// 두 기기에 같은 값을 입력하면 그 코드끼리만 연결되는 페어링 코드(PIN). 비우면 같은 앱끼리 연결.
    @Published var pairingCode: String {
        didSet { UserDefaults.standard.set(pairingCode, forKey: "pairingCode") }
    }
    /// 리모컨 측에서 표시할, 플레이어가 보내온 현재 곡 정보
    @Published var nowPlaying: NowPlayingMessage?
    /// 지금 재생을 맡은 엔진. 재생 화면·미니 플레이어는 이쪽의 정보를 보여 주고 버튼도 이쪽으로 간다.
    @Published var activeEngine: PlaybackEngine = .appleMusic {
        didSet { if oldValue != activeEngine { sendKeepAliveSuspension() } }
    }
    /// 아이패드의 FWPlayer(외장하드 파일 재생)와의 연결
    let fw = FWPlayerClient()
    /// 사용자가 엔진을 직접 바꾼 직후에는 옛 상태가 늦게 도착해 되돌리지 않도록 잠시 자동 전환을 막는다
    var engineGuardUntil = Date.distantPast
    /// 현재 앨범아트에서 추출한 포인트 컬러(곡이 바뀌면 액센트가 바뀜). 아트 없으면 흰색.
    @Published var accent: Color = .white
    /// 제어할 음악 앱 (Music / Classical)
    @Published var musicSource: MusicAppSource = .music

    /// Apple Music Classical 브랜드 — 깊은 마룬
    static let classicalAccent = Color(red: 0.42, green: 0.07, blue: 0.17)

    /// 지금 Classical 소스인지 — 플레이어는 자기 설정, 리모컨은 수신한 sourceApp 으로 판단
    var isClassical: Bool {
        if role == .player { return musicSource == .classical }
        return nowPlaying?.sourceApp == MusicAppSource.classical.rawValue
    }

    /// 화면 테마 색 — Classical 이면 마룬, 아니면 앨범아트 포인트 컬러
    var themeAccent: Color { isClassical ? Self.classicalAccent : accent }
    /// 리모컨 측 진행 위치(플레이어가 1초마다 보내옴) + 받은 시각(로컬 보간용)
    @Published var playback: PlaybackPosition?
    var playbackReceivedAt = Date()

    /// 리모컨: 현재 곡 가사 (없으면 nil) / 조회 중 여부
    @Published var lyrics: Lyrics?
    @Published var lyricsLoading = false
    private var lyricsKey: String?

    /// 리모컨: 현재 선택된 탭 (홈 / 새로운 음악 / 보관함 / 검색 / 리모콘)
    /// 마지막으로 보던 탭을 기억해 다시 켤 때 복원한다.
    @Published var remoteTab: RemoteTab = RemoteTab(rawValue: UserDefaults.standard.string(forKey: "remoteTab") ?? "") ?? .home {
        didSet { UserDefaults.standard.set(remoteTab.rawValue, forKey: "remoteTab") }
    }
    /// 재생 화면(Now Playing)을 미니플레이어에서 펼쳐 전체화면으로 표시 중인지
    @Published var showNowPlaying = false
    /// 리모컨: 플레이어에게 받은 라이브러리 목록 (요청별 캐시)
    @Published var libraryLists: [LibraryRequest: LibraryListMessage] = [:]
    /// 리모컨: 응답을 기다리는 요청
    @Published var libraryLoading: Set<LibraryRequest> = []
    /// 요청별 토큰: 이전 요청의 타임아웃이 새 요청의 로딩 표시를 지우지 않도록 구분한다.
    private var libraryLoadingTokens: [LibraryRequest: UUID] = [:]
    /// 리모컨: 라이브러리에서 재생을 요청한 뒤 새 곡 정보가 올 때까지 true (Now Playing 에 '준비 중' 표시)
    @Published var awaitingPlayback = false
    private var awaitingFromTitle: String?
    private var awaitingToken: UUID?
    /// 리모컨: "다음에 재생/맨 뒤에 추가" 확인 토스트(잠깐 표시)
    @Published var enqueueToast: String?
    var enqueueToastToken: UUID?
    /// 플레이어: 출력 샘플레이트는 곡이 시작된 직후엔 DAC 가 아직 전환 전일 수 있어, 곡 시작/재생 재개 뒤 1.5초·4초에 다시 읽어 보낸다.
    private var outputRefreshToken = UUID()
    private var lastOutputTrackKey = ""
    private var lastOutputWasPlaying = false
    /// 플레이어: 해시 → 앨범아트 (리모컨이 요청하면 돌려준다)
    private let wireArtwork = BoundedCache<String, Data>(capacity: 30)
    /// 리모컨: 받아 둔 앨범아트 (해시 → JPEG). 같은 곡의 반복 전송을 없앤다.
    private let remoteArtwork = BoundedCache<String, Data>(capacity: 30)
    private var pendingArtwork: Set<String> = []
    /// 플레이어: 이 시각까지는 볼륨 반영 후 곡 정보 에코를 생략(드래그 중간값)
    private var volumeQuietUntil = Date.distantPast
    /// 리모컨: 재생/일시정지 낙관적 갱신 — 이 시각까지는 플레이어가 보낸 낡은 상태가 화면을 되돌리지 않게 한다.
    var optimisticPlayUntil = Date.distantPast
    var optimisticPlaying = false
    var lastNowPlayingAt = Date.distantPast
    /// 리모컨: 곡별 즐겨찾기(별표) 상태 (카탈로그 곡 ID → 즐겨찾기 여부). 플레이어가 알려 준 값.
    /// 이 앱이 방금 바꾼 즐겨찾기 값(서버 목록이 동기화되기 전까지 우선한다)
    @Published var favorites: [String: Bool] = [:] { didSet { favoritesRevision &+= 1 } }
    /// '좋아하는 음악' 목록에 있는 곡들의 카탈로그 ID (플레이어가 알려 준 값)
    @Published var favoriteSet: Set<String> = [] { didSet { favoritesRevision &+= 1 } }
    /// 같은 목록의 보관함 곡 번호(persistentID) — 곡 ID 가 비어 있는 곡도 별을 표시하기 위해
    @Published var favoriteItemSet: Set<String> = [] { didSet { favoritesRevision &+= 1 } }
    /// 별표 표시가 바뀔 때마다 올라가는 번호 — 곡 목록이 이 값이 바뀔 때만 다시 그려지게 한다
    @Published var favoritesRevision = 0
    /// '좋아하는 음악' 목록을 한 번이라도 받았는지(받기 전에는 별표 상태를 모른다)
    var favoriteSetLoaded = false
    var favoriteOverrideTimes: [String: Date] = [:]
    var lastFavoriteSetRequest = Date.distantPast
    /// 리모컨: 상대(플레이어)에게서 받은 최근 진단 로그
    @Published var peerLog: [String] = []
    /// 목록 요청 시각 (응답까지 걸린 시간을 진단 로그에 남기기 위함)
    private var libraryRequestedAt: [LibraryRequest: Date] = [:]
    /// 리모컨: 가장 최근에 '플레이리스트에 추가'를 보낸 플레이리스트 (성공 응답 때 그 목록을 갱신)
    var lastAddedPlaylistID: String?
    /// 리모컨: 목록 썸네일 지연 로딩
    let thumbs = ThumbStore()
    /// 스트리밍(보관함에 없는) 곡의 앨범아트 — 곡 ID 로 Apple 서버에서 직접 받는다
    let catalogArt = CatalogArtStore()
    /// 리모컨: 컬렉션별 '내 순서' (키 "category:id" → 곡 ID 순서). 이 앱 안에서만 유효하며 Music 앱 자체의 순서는 바뀌지 않는다.
    @Published var customOrders: [String: [String]] = {
        guard let d = UserDefaults.standard.data(forKey: "customOrders"),
              let v = try? JSONDecoder().decode([String: [String]].self, from: d) else { return [:] }
        return v
    }()
    /// 리모컨: 플레이어가 알려 준, 이 앱이 관리하는 재생 대기열
    @Published var appQueue: [QueueEntry] = []
    /// 이미 재생한 곡(오래된 것부터) — 대기열 화면에 함께 보여 준다
    @Published var appQueueHistory: [QueueEntry] = []
    /// 리모컨: 곡 메뉴 "앨범으로 이동" 요청 — 보관함 화면이 이 값을 보고 해당 앨범으로 이동한다.
    @Published var pendingAlbumNav: LibraryCollectionRef?
    /// Now Playing 의 "앨범으로 이동" 중 라이브러리 ID 가 없는(스트리밍) 곡: '현재 앨범' 화면으로 이동
    @Published var pendingCurrentAlbumNav = false
    /// 리모컨: 가장 최근에 연 플레이리스트 (재생 중인 플레이리스트를 못 찾을 때 대신 연다)
    @Published var lastOpenedPlaylist: LibraryCollectionRef? = {
        guard let data = UserDefaults.standard.data(forKey: "lastOpenedPlaylist") else { return nil }
        return try? JSONDecoder().decode(LibraryCollectionRef.self, from: data)
    }() {
        didSet {
            if let ref = lastOpenedPlaylist, let data = try? JSONEncoder().encode(ref) {
                UserDefaults.standard.set(data, forKey: "lastOpenedPlaylist")
            } else {
                UserDefaults.standard.removeObject(forKey: "lastOpenedPlaylist")
            }
        }
    }
    /// 리모컨: 현재 앨범 목차를 마지막으로 요청한 앨범 키 (앨범이 바뀔 때만 다시 요청)
    var fetchedAlbumKey: String?

    /// 현재 곡의 앨범 식별 키(앨범명 + 앨범 아티스트)
    var currentAlbumKey: String? {
        guard let np = nowPlaying, !np.title.isEmpty else { return nil }
        let artist = (np.albumArtist?.isEmpty == false ? np.albumArtist : nil) ?? np.artist
        return "\(np.album)|\(artist)".lowercased()
    }

    let multipeer = MultipeerService()
    let music = MusicController()
    let volume = VolumeController()
    let library = MusicLibraryProvider()

    private var cancellables = Set<AnyCancellable>()

    init() {
        let saved = UserDefaults.standard.string(forKey: "role") ?? DeviceRole.unset.rawValue
        role = DeviceRole(rawValue: saved) ?? .unset
        pairingCode = UserDefaults.standard.string(forKey: "pairingCode") ?? ""
        let savedSource = UserDefaults.standard.string(forKey: "musicSource") ?? MusicAppSource.music.rawValue
        musicSource = MusicAppSource(rawValue: savedSource) ?? .music
        music.preferredSource = musicSource
        if role != .player { loadCachedLists() }
        wire()
        resumeNetworkingIfNeeded()
    }

    // MARK: - 플레이리스트 목록 디스크 캐시 (리모컨: 오프라인에서도 마지막 목록 표시)

    /// 디스크에서 불러온 뒤 아직 플레이어에게 새로 받지 않은 요청 — 연결되면 다시 받아 갱신한다.
    private var staleCachedRequests: Set<LibraryRequest> = []
    private static func cacheURL(_ category: LibraryCategory) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("library.\(category.rawValue).cache.json")
    }

    /// 홈 '최근 추가' 그리드 전용 캐시 파일
    private static var homeRecentCacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("library.home.recent.cache.json")
    }

    /// 마지막으로 받은 전체 목록(플레이리스트·앨범·아티스트·곡)을 디스크에서 불러온다.
    private func loadCachedLists() {
        for cat in LibraryCategory.browsable {
            let req = LibraryRequest(category: cat)
            guard let url = Self.cacheURL(cat), let data = try? Data(contentsOf: url),
                  let list = try? JSONDecoder().decode(LibraryListMessage.self, from: data),
                  list.request == req, list.error == nil, !list.items.isEmpty else { continue }
            libraryLists[req] = list
            staleCachedRequests.insert(req)
        }
        // 홈 '최근 추가': 앱을 켜면 이전 결과를 바로 보여 주고, 연결되면 새로 받아 갱신한다
        if let url = Self.homeRecentCacheURL, let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode(LibraryListMessage.self, from: data),
           list.request == .homeRecent, list.error == nil, !list.items.isEmpty {
            libraryLists[.homeRecent] = list
            staleCachedRequests.insert(.homeRecent)
        }
    }

    private func saveCachedList(_ list: LibraryListMessage) {
        let req = list.request
        if req == .homeRecent, list.error == nil, !list.items.isEmpty, let url = Self.homeRecentCacheURL {
            DispatchQueue.global(qos: .utility).async {
                if let data = try? JSONEncoder().encode(list) { try? data.write(to: url, options: .atomic) }
            }
            return
        }
        guard req.collectionID == nil, req.current != true, req.sort == nil, req.limit == nil,
              LibraryCategory.browsable.contains(req.category),
              list.error == nil, !list.items.isEmpty, let url = Self.cacheURL(req.category) else { return }
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(list) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// 앱 재실행 시 저장된 역할이 있으면 Multipeer 탐색을 다시 켠다.
    func resumeNetworkingIfNeeded() {
        switch role {
        case .player:
            startPositionUpdates()
            guard !multipeer.isActive else { return }
            multipeer.start(role: .player, code: pairingCode)
            music.requestAuthAndStart()
            startFilesMonitor()
        case .remote:
            fw.start()   // 이미 찾는 중이면 아무것도 하지 않는다
            guard !multipeer.isActive else { return }
            multipeer.start(role: .remote, code: pairingCode)
        case .unset:
            break
        }
    }

    /// Music / Classical 선택만 변경 (앱은 열지 않음)
    func selectMusicSource(_ source: MusicAppSource) {
        musicSource = source
        UserDefaults.standard.set(source.rawValue, forKey: "musicSource")
        music.preferredSource = source
        clearNowPlayingDisplay()
        music.invalidateAndRefresh()
    }

    /// 선택한 음악 앱을 연다 (별도 버튼용)
    @discardableResult
    func launchSelectedMusicApp() -> Bool {
        for url in musicSource.candidateURLs {
            guard UIApplication.shared.canOpenURL(url) else { continue }
            UIApplication.shared.open(url)
            return true
        }
        return false
    }

    /// 앱 전환·복귀 시 곡 정보를 다시 읽는다.
    func refreshNowPlayingFromSystem() {
        music.invalidateAndRefresh()
    }

    /// 화면 켜짐·포그라운드 복귀 시 연결·곡정보를 복구한다.
    /// - Parameter awayFor: 백그라운드에 있던 시간(초). 몇 초 넘게 멈췄다 오면 LAN 연결을 새로 만든다.
    func onBecomeActive(awayFor: TimeInterval = 0) {
        resumeNetworkingIfNeeded()
        if awayFor > 3 { multipeer.refreshLANAfterBackground() }
        multipeer.wakeUp()
        switch role {
        case .player:
            fw.appDidBecomeActive()
            if multipeer.isConnected {
                music.invalidateAndRefresh()
            }
        case .remote:
            fw.appDidBecomeActive()
            // wakeUp 이 비동기라 연결 확인을 잠시 뒤에 한다
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.multipeer.isConnected else { return }
                self.sendCommand(.syncNowPlaying)
                self.thumbs.resendMissing()   // 끊긴 동안 못 받은 썸네일 재요청
                self.requestFavoriteSet(force: true)   // 곡 목록의 별표 표시용
            }
        case .unset:
            break
        }
    }

    /// 이전 앱의 앨범아트/제목이 남지 않도록 표시 상태를 초기화한다.
    private func clearNowPlayingDisplay() {
        nowPlaying = nil
        lastArtwork = nil
        accent = .white
        playback = nil
        catalogByTrack.removeAll()
        artworkByTrack.removeAll()
    }

    private func wire() {
        // 리모컨 명령 수신 → 플레이어가 실행
        library.nowPlayingHint = { [weak self] in self?.music.current }
        // 라이브러리 재생이 실제로 시작되면(시작 곡 보정 포함) 곡 정보·진행 위치를 다시 보낸다.
        library.onPlaybackStarted = { [weak self] in
            self?.music.publishBurst(force: true)
            self?.sendPosition()
        }
        multipeer.onCommand = { [weak self] cmd in
            self?.handle(cmd)
        }
        // 플레이어: 앱이 관리하는 대기열이 바뀌면 리모컨에 전송
        library.onQueueChanged = { [weak self] in self?.sendQueue() }
        // 플레이어: DAC 연결/해제 등 출력 경로가 바뀌면 곡 정보(출력 표시) 갱신
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self, self.role == .player else { return }
            self.sendEnrichedNowPlaying()
            self.scheduleOutputRefresh()   // 경로가 바뀐 직후엔 값이 아직 안정되지 않았을 수 있다
        }
        // 리모컨: 명령 결과(ack) / 썸네일 / 대기열 수신
        thumbs.send = { [weak self] ids in
            self?.multipeer.send(Packet(command: CommandMessage(command: .requestThumbs, thumbIDs: ids)))
        }
        multipeer.onThumbs = { [weak self] entries in self?.thumbs.receive(entries) }
        multipeer.onQueue = { [weak self] q in
            self?.appQueue = q.entries
            self?.appQueueHistory = q.history ?? []
        }
        multipeer.onAck = { [weak self] ack in self?.handleAck(ack) }
        multipeer.onLog = { [weak self] lines in DispatchQueue.main.async { self?.peerLog = lines } }
        multipeer.onFavoriteSet = { [weak self] msg in
            DispatchQueue.main.async {
                self?.applyFavoriteSet(Set(msg.storeIDs), items: Set(msg.itemIDs), name: msg.playlistName)
            }
        }
        multipeer.onFavorite = { [weak self] state in
            DispatchQueue.main.async {
                guard let self, let loved = state.loved else { return }
                self.favorites[state.storeID] = loved
                self.favoriteOverrideTimes[state.storeID] = Date()
            }
        }
        multipeer.onArtwork = { [weak self] a in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingArtwork.remove(a.id)
                guard let d = a.jpeg, !d.isEmpty else { return }
                self.remoteArtwork.set(d, for: a.id)
                if var np = self.nowPlaying, np.artworkID == a.id, np.artworkJPEG == nil {
                    np.artworkJPEG = d
                    self.nowPlaying = np
                    self.updateAccent(from: d)
                }
            }
        }
        // 플레이어 곡정보 수신 → 리모컨 표시 + 포인트 컬러 갱신
        multipeer.onNowPlaying = { [weak self] np in
            DispatchQueue.main.async {
                guard let self else { return }
                var np = np
                // 외장하드(파일)를 재생 중이면 Apple Music 쪽 정보로 화면을 덮어쓰지 않는다.
                // 단, Apple Music 이 실제로 재생 중이라고 알려 오면(아이패드에서 직접 시작한 경우 등) 엔진을 되돌린다.
                if self.activeEngine == .files {
                    guard np.isPlaying, Date() >= self.engineGuardUntil else { return }
                    self.activeEngine = .appleMusic
                }
                if Date() < self.optimisticPlayUntil { np.isPlaying = self.optimisticPlaying }
                self.lastNowPlayingAt = Date()
                // 앨범아트는 해시로 온다: 캐시에 있으면 즉시 채우고, 없으면 따로 요청(도착하면 채움)
                var artPending = false
                if np.artworkJPEG == nil, let id = np.artworkID {
                    if let d = self.remoteArtwork.value(for: id) { np.artworkJPEG = d }
                    else { artPending = true; self.requestArtwork(id) }
                } else if let d = np.artworkJPEG, let id = np.artworkID {
                    self.remoteArtwork.set(d, for: id)   // 이전 빌드 플레이어처럼 이미지가 같이 온 경우
                }
                self.nowPlaying = np
                if !artPending { self.updateAccent(from: np.artworkJPEG) }   // 대기 중엔 포인트 컬러가 흰색으로 깜빡이지 않게
                self.updateLyrics(for: np)
                if self.awaitingPlayback, np.title != self.awaitingFromTitle {
                    self.awaitingPlayback = false
                }
            }
        }
        // 리모컨: 진행 위치 수신 → 보간용 기준값 저장
        multipeer.onPosition = { [weak self] pos in
            DispatchQueue.main.async {
                guard let self, self.activeEngine == .appleMusic else { return }
                var pos = pos
                if Date() < self.optimisticPlayUntil { pos.isPlaying = self.optimisticPlaying }
                self.playback = pos
                self.playbackReceivedAt = Date()
            }
        }
        // 리모컨: 라이브러리 목록 수신
        multipeer.onLibrary = { [weak self] list in
            guard let self else { return }
            self.libraryLists[list.request] = list
            if let t0 = self.libraryRequestedAt.removeValue(forKey: list.request) {
                AppLog.shared.add("목록", "\(list.request.category.rawValue) \(list.items.count)개 · 응답까지 "
                                  + String(format: "%.1f초", Date().timeIntervalSince(t0)))
            }
            // 곡 목록을 전부 받았으면, 저장된 '내 순서'에서 삭제된 곡을 걷어낸다
            if let cid = list.request.collectionID, list.error == nil, list.totalCount == list.items.count {
                let key = self.orderKey(list.request.category, cid)
                if let order = self.customOrders[key] {
                    let pruned = CustomOrder.prune(order, keeping: Set(list.items.map { $0.id }))
                    if pruned.count != order.count {
                        if pruned.isEmpty { self.resetOrder(key: key) } else { self.setOrder(pruned, key: key) }
                    }
                }
            }
            self.staleCachedRequests.remove(list.request)
            self.saveCachedList(list)
            self.libraryLoading.remove(list.request)
            self.libraryLoadingTokens[list.request] = nil
            // '현재' 요청의 결과는 찾아낸 컬렉션 ID 로도 캐시해 상세 화면이 바로 쓰게 한다.
            if list.request.current == true, let cid = list.collectionID, list.error == nil {
                var concrete = list
                concrete.request = LibraryRequest(category: list.request.category, collectionID: cid)
                self.libraryLists[concrete.request] = concrete
            }
        }
        // 플레이어 곡정보 변동 → 메타데이터/모드 보강 후 전송 + 포인트 컬러 갱신
        music.onNowPlayingChanged = { [weak self] np in
            guard let self else { return }
            let enriched = self.enrichNowPlaying(np)
            // 직전 곡을 '재생한 곡' 목록에 쌓는다(보류 편집 적용보다 먼저)
            self.library.noteNowPlaying(itemID: enriched.itemID, storeID: enriched.storeID,
                                        title: enriched.title, artist: enriched.artist)
            // 곡이 넘어가는 순간: 보류된 대기열 편집(순서 변경·삭제)을 시스템 큐에 적용한다
            self.library.applyPendingQueueEdit(itemID: enriched.itemID, storeID: enriched.storeID)
            // 앱이 만들지 않은 재생(다른 곡을 직접 재생)이면 낡은 대기열 기록을 비운다
            self.library.invalidateQueueIfForeign(itemID: enriched.itemID, storeID: enriched.storeID)
            self.sendNowPlayingToRemote(enriched)
            // 곡이 바뀌었거나 재생이 (다시) 시작됐으면 DAC 전환 뒤 샘플레이트를 다시 읽는다
            let key = self.trackKey(enriched)
            if enriched.isPlaying, !self.lastOutputWasPlaying || key != self.lastOutputTrackKey {
                self.scheduleOutputRefresh()
            }
            self.lastOutputTrackKey = key
            self.lastOutputWasPlaying = enriched.isPlaying
            DispatchQueue.main.async {
                self.nowPlaying = enriched
                self.updateAccent(from: enriched.artworkJPEG)
                self.fetchCatalogInfo(for: enriched)
            }
        }
        // 볼륨이 실제 반영된 뒤에야 정확한 값을 다시 전송
        volume.onVolumeApplied = { [weak self] in
            guard let self, Date() >= self.volumeQuietUntil else { return }
            self.music.publishSoon()
        }
        // 연결 상태 변화(플레이어 측): 연결되면 곡정보 갱신 + 진행위치 송신 시작
        multipeer.$isConnected
            .removeDuplicates()
            .sink { [weak self] connected in
                // 리모컨: 연결되면 지금 엔진에 맞는 무음 오디오 상태를 플레이어에 알린다(끊긴 사이 엔진이 바뀌었을 수 있어서)
                if connected, let self, self.role == .remote {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.sendKeepAliveSuspension() }
                }
                guard let self, self.role == .player else { return }
                if connected {
                    // 세션 핸드셰이크 직후 대용량 전송이 연결을 깨뜨리지 않도록 잠시 대기
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        guard let self, self.multipeer.isConnected else { return }
                        self.music.invalidateAndRefresh()
                    }
                }
                // 진행바는 연결 여부와 무관하게 플레이어가 항상 갱신(끊겨도 로컬 표시 유지)
                self.startPositionUpdates()
            }
            .store(in: &cancellables)
        wireFilesBridge()
    }

    /// FWPlayer 의 상태·앨범아트가 바뀌면 파일 재생 중인 화면을 갱신한다(@Published 는 값이 바뀌기 직전에 알리므로 한 박자 뒤에 읽는다)
    private func wireFilesBridge() {
        // 아이패드(플레이어): 같은 기기의 FWPlayer 가 재생·로딩 중이면 무음 오디오를 쉰다
        fw.$state
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateFilesBusy() } }
            .store(in: &cancellables)
        fw.$status
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateFilesBusy() } }
            .store(in: &cancellables)
        fw.onPlayerError = { [weak self] message in
            DispatchQueue.main.async { self?.showToast("⚠️ FWPlayer 재생 오류: \(message)") }
        }
        fw.$state
            .sink { [weak self] _ in DispatchQueue.main.async { self?.fwStateChanged() } }
            .store(in: &cancellables)
        fw.$artworkByTrack
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.applyFilesNowPlayingIfActive() } }
            .store(in: &cancellables)
        fw.$status
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.objectWillChange.send() } }
            .store(in: &cancellables)
        fw.$catalogByTrack
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.applyFilesNowPlayingIfActive() } }
            .store(in: &cancellables)
    }

    // MARK: - 역할 시작
    func startPlayer() {
        role = .player
        multipeer.start(role: .player, code: pairingCode)
        music.requestAuthAndStart()
        startPositionUpdates()
        startFilesMonitor()
    }

    func startRemote() {
        role = .remote
        multipeer.start(role: .remote, code: pairingCode)
        fw.start()   // 같은 와이파이의 FWPlayer(외장하드 재생)도 찾는다
    }

    func resetRole() {
        fw.stop()
        BackgroundKeepAlive.fileBusy = false
        activeEngine = .appleMusic
        multipeer.stop()
        stopPositionUpdates()
        nowPlaying = nil
        playback = nil
        libraryLists.removeAll()
        libraryLoading.removeAll()
        libraryLoadingTokens.removeAll()
        awaitingPlayback = false
        fetchedAlbumKey = nil
        lyrics = nil
        lyricsKey = nil
        lyricsLoading = false
        remoteTab = .home
        showNowPlaying = false
        role = .unset
    }

    // MARK: - 리모컨 → 명령 전송
    private static let userCommands: Set<RemoteCommand> =
        [.play, .pause, .playPause, .next, .prev, .toggleRepeat, .toggleShuffle]
    func sendCommand(_ c: RemoteCommand) {
        // 외장하드(파일)를 재생 중이면 재생 관련 명령은 FWPlayer 로 보낸다
        if role == .remote, activeEngine == .files, routeToFiles(c) { return }
        // 연결이 없으면 조용히 사라지지 않고 바로 알린다(재생·이동·반복·셔플 같은 사용자 조작만)
        if Self.userCommands.contains(c) {
            guard requireConnection() else { return }
            Haptics.light()
        }
        multipeer.send(Packet(command: CommandMessage(command: c, volume: nil),
                              nowPlaying: nil))
    }

    /// final == false: 드래그 중간값(unreliable, 에코 없음). true: 손을 뗀 최종값(reliable, 정확한 상태 에코).
    func sendVolume(_ v: Float, final: Bool = true) {
        if final { Haptics.light() }
        if role == .remote, activeEngine == .files {
            // FWPlayer 가 비트퍼펙트·DSD(DoP) 중이면 앱 볼륨을 100% 로 고정하므로, 그 판단은 FWPlayer 에 맡기고 값만 보낸다
            fw.setVolume(Double(v))
            return
        }
        multipeer.send(Packet(command: CommandMessage(command: .setVolume, volume: v, quiet: final ? nil : true)),
                       reliable: final)
    }

    /// 진행바 드래그 → 구간 이동. 플레이어는 로컬에서 직접 이동, 리모컨은 명령 전송.
    func sendSeek(to time: Double) {
        if role == .remote, activeEngine == .files {
            fw.seek(to: time)
            return
        }
        if role == .player {
            MPMusicPlayerController.systemMusicPlayer.currentPlaybackTime = time
            sendPosition()
        } else {
            multipeer.send(Packet(command: CommandMessage(command: .seek, seekTime: time)))
        }
    }

    // MARK: - 리모컨: 가사

    /// 곡이 바뀌면 가사를 다시 찾는다: 곡 내장 가사 → LRCLIB.
    func updateLyrics(for np: NowPlayingMessage) {
        guard role == .remote, !np.title.isEmpty, np.title != "재생 중인 곡 없음" else { return }
        let key = LyricsService.key(title: np.title, artist: np.artist)

        // 내장 가사는 곡 정보보다 늦게 실려 올 수 있으므로 같은 곡이어도 반영한다.
        if let embedded = np.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !embedded.isEmpty {
            lyricsKey = key
            lyricsLoading = false
            let synced = LyricsService.parseLRC(embedded)
            let l = Lyrics(plain: synced.isEmpty ? embedded : nil,
                           synced: synced.isEmpty ? nil : synced,
                           source: "곡 내장 가사")
            if lyrics != l { lyrics = l }
            return
        }
        guard key != lyricsKey else { return }
        lyricsKey = key
        lyrics = nil
        lyricsLoading = true
        let title = np.title, artist = np.artist, album = np.album
        // 곡 길이를 알면 같이 보내 정확도를 높인다(진행 위치 패킷이 곡 정보보다 늦을 수 있어 잠시 대기)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, self.lyricsKey == key else { return }
            let duration = self.playback?.duration
            let found = await LyricsService.shared.lyrics(title: title, artist: artist, album: album,
                                                          duration: duration)
            guard self.lyricsKey == key else { return }   // 그새 곡이 바뀌었으면 폐기
            self.lyrics = found
            self.lyricsLoading = false
        }
    }

    // MARK: - 리모컨 → 라이브러리 목록 요청 / 재생

    /// 라이브러리 목록을 요청한다. 이미 받아둔 목록이 있으면 force 일 때만 다시 요청.
    func requestLibrary(_ request: LibraryRequest, force: Bool = false) {
        guard multipeer.isConnected else { return }
        if !force, libraryLists[request] != nil, !staleCachedRequests.contains(request) { return }
        if libraryLoading.contains(request) { return }
        libraryLoading.insert(request)
        libraryRequestedAt[request] = Date()
        let token = UUID()
        libraryLoadingTokens[request] = token
        multipeer.send(Packet(command: CommandMessage(command: .requestLibrary, library: request)))
        // 응답이 오지 않으면(연결 끊김 등) 로딩 표시를 풀어 다시 시도할 수 있게 한다.
        // 그사이 같은 요청을 다시 보냈다면 그 요청의 타이머가 처리하므로 건드리지 않는다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.libraryLoadingTokens[request] == token else { return }
            self.libraryLoadingTokens[request] = nil
            self.libraryLoading.remove(request)
        }
    }

    /// '현재 앨범' / '현재 플레이리스트' 를 이전 결과를 지우고 새로 요청한다.
    func requestCurrent(_ category: LibraryCategory) {
        let req = LibraryRequest(category: category, current: true)
        libraryLists[req] = nil
        libraryLoading.remove(req)
        libraryLoadingTokens[req] = nil
        requestLibrary(req, force: true)
    }

    /// 라이브러리 항목을 아이패드에서 재생하고 Now Playing 탭으로 돌아간다.
    /// 이전 곡 버튼. 곡을 3초 넘게 들었으면 지금 곡을 처음부터 다시 재생하고, 아니면 이미 재생한 곡 목록을 거슬러 올라간다.
    /// (연달아 눌러 계속 거슬러 올라갈 수 있다. 재생한 곡이 없으면 시스템의 이전 곡 동작을 쓴다.)
    func stepBack() {
        let player = MPMusicPlayerController.systemMusicPlayer
        if player.currentPlaybackTime > 3, !library.justSteppedBack {
            player.skipToBeginning()
            return
        }
        if library.playPreviousFromHistory() { return }
        music.prev()
    }

    /// 지정한 곡들을 이 순서의 재생 큐로 만들어 첫 곡부터 재생한다('지금 재생' / '여기서부터 재생').
    func playEntries(_ entries: [QueueEntry]) {
        guard !entries.isEmpty else { return }
        playLibrary(PlayLibraryRequest(category: .songLibrary, queue: entries))
    }

    /// 지금 재생 중인(또는 일시정지한) 곡이 있는지
    var hasCurrentTrack: Bool {
        guard let np = nowPlaying else { return false }
        return !np.title.isEmpty && np.title != "재생 중인 곡 없음"
    }

    /// 곡 행을 탭해 재생: 이미 재생 중인 곡이 있으면 그 곡을 대기열 맨 앞에 넣고, 듣던 곡(끝나지 않음)과 기존 대기열은
    /// 한 칸씩 뒤로 밀려 그 뒤에 이어진다(대기열이 지워지지 않는다).
    /// 대기열을 아는지는 이 기기(리모컨)가 판단하지 않는다 — 아이폰이 가진 대기열 사본은 앱을 켠 직후나 다시 연결한 직후에는
    /// 비어 있어서, 그걸로 판단하면 대기열을 덮어쓰게 됐다. 순서를 아는지 모르는지는 아이패드가 정한다.
    /// 아무것도 재생 중이 아니면 예전처럼 fromHere(목록에서 그 곡부터 끝까지 재생)를 실행한다.
    func playNow(_ item: LibraryItem, fromHere: () -> Void) {
        guard hasCurrentTrack else {
            fromHere()
            return
        }
        playLibrary(PlayLibraryRequest(category: .songLibrary, queue: [queueEntry(item)], keepQueue: true))
    }

    /// 재생한 곡 목록의 index 번째 곡부터 가장 최근 곡까지를 대기열 맨 앞에 넣어 다시 재생한다.
    /// 듣던 곡과 기존 대기열은 그 뒤로 밀려 이어진다. 옮겨진 곡들은 재생한 곡 목록에서 빠진다.
    func playFromHistory(at index: Int) {
        guard index >= 0, index < appQueueHistory.count else { return }
        let entries = Array(appQueueHistory[index...])
        appQueueHistory = Array(appQueueHistory[..<index])   // 화면은 먼저 바꾸고 아이패드가 확정한다
        playLibrary(PlayLibraryRequest(category: .songLibrary, queue: entries, keepQueue: true, trimHistoryFrom: index))
    }

    /// 목록 곡 → 대기열 항목
    func queueEntry(_ item: LibraryItem) -> QueueEntry {
        QueueEntry(id: item.id, title: item.title, artist: item.artistName, storeID: item.storeID)
    }

    func playLibrary(_ request: PlayLibraryRequest, showNowPlaying: Bool = true) {
        prepareAppleMusicEngine()
        multipeer.send(Packet(command: CommandMessage(command: .playLibrary, play: request)))
        // 새 곡 정보가 올 때까지 이전 곡이 그대로 보이지 않도록 '재생 준비 중' 으로 표시한다.
        awaitingPlayback = true
        awaitingFromTitle = nowPlaying?.title
        let token = UUID()
        awaitingToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            // 같은 곡을 다시 고른 경우 등 제목이 안 바뀌어도 3초 뒤에는 해제
            guard let self, self.awaitingToken == token else { return }
            self.awaitingPlayback = false
        }
        if showNowPlaying { withAnimation { self.showNowPlaying = true } }
    }

    // MARK: - 플레이어 로컬 셔플/반복 토글 (PlayerView 용)
    func togglePlayerShuffle() {
        let sp = MPMusicPlayerController.systemMusicPlayer
        sp.shuffleMode = (sp.shuffleMode == .off) ? .songs : .off
        sendEnrichedNowPlaying()
    }

    func togglePlayerRepeat() {
        let sp = MPMusicPlayerController.systemMusicPlayer
        sp.repeatMode = Self.nextRepeat(sp.repeatMode)
        sendEnrichedNowPlaying()
    }

    /// 리모컨에서 보간한 현재 경과 시간(초) — 재생 중이면 받은 시점부터 흐른 시간을 더함
    func currentElapsed() -> Double {
        guard let p = playback else { return 0 }
        let extra = p.isPlaying ? Date().timeIntervalSince(playbackReceivedAt) : 0
        return min(p.duration, max(0, p.elapsed + extra))
    }

    // MARK: - 플레이어 측 명령 실행
    private func handle(_ cmd: CommandMessage) {
        let sp = MPMusicPlayerController.systemMusicPlayer
        switch cmd.command {
        case .play:       music.play()
        case .pause:      music.pause()
        case .playPause:  music.togglePlayPause()
        case .next:       music.next()
        case .prev:       stepBack()
        // 볼륨 명령은 실제 반영 후 volume.onVolumeApplied → publishSoon 으로 전송됨
        case .volumeUp:   volume.changeVolume(by: 0.0625)
        case .volumeDown: volume.changeVolume(by: -0.0625)
        case .setVolume:
            // 드래그 중간값은 곡 정보(앨범아트 포함) 에코를 잠시 막고, 최종값은 정상 에코
            volumeQuietUntil = cmd.quiet == true ? Date().addingTimeInterval(0.4) : .distantPast
            if let v = cmd.volume { volume.setVolume(v) }
        case .syncNowPlaying:
            music.invalidateAndRefresh()
            sendQueue()
        case .toggleRepeat:
            sp.repeatMode = Self.nextRepeat(sp.repeatMode)
            sendEnrichedNowPlaying()
        case .toggleShuffle:
            sp.shuffleMode = (sp.shuffleMode == .off) ? .songs : .off
            sendEnrichedNowPlaying()
        case .seek:
            if let t = cmd.seekTime {
                sp.currentPlaybackTime = t
                sendPosition()
            }
        case .requestLibrary:
            guard let req = cmd.library else { return }
            library.list(req) { [weak self] list in
                self?.multipeer.send(Packet(library: list))
            }
        case .playLibrary:
            guard let req = cmd.play else { return }
            // 곡 정보는 재생 준비가 끝난 뒤(onPlaybackStarted) 보낸다.
            // 여기서 바로 보내면 바뀌기 전 곡이 다시 전송돼 리모컨에 이전 곡이 잠깐 보인다.
            library.play(req)
        case .enqueueNext, .enqueueLater:
            guard let e = cmd.enqueue else { return }
            let ok = library.enqueue(itemID: e.itemID, next: cmd.command == .enqueueNext,
                                     title: e.title, artist: e.artist, storeID: e.storeID)
            multipeer.send(Packet(ack: AckMessage(command: cmd.command, ok: ok,
                                                  message: ok ? nil : "이 곡을 아이패드에서 찾지 못했습니다(보관함에 없고 목록 정보도 없음). 목록을 새로고침한 뒤 다시 시도해 보세요.",
                                                  title: e.title)))
        case .requestThumbs:
            guard let ids = cmd.thumbIDs, !ids.isEmpty else { return }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                let entries = self.library.thumbs(for: ids)
                DispatchQueue.main.async { self.multipeer.send(Packet(thumbs: entries)) }
            }
        case .requestQueue:
            sendQueue()
        case .clearQueue:
            library.clearQueue()
        case .saveQueue:
            guard let r = cmd.saveQueue else { return }
            library.saveQueueAsPlaylist(name: r.name, includeHistory: r.includeHistory) { [weak self] saved, total in
                let message: String?
                if saved == 0 { message = total == 0 ? "저장할 곡이 없습니다." : "플레이리스트를 만들지 못했습니다(아이패드 미디어 라이브러리 권한 확인)." }
                else if saved < total { message = "\(total)곡 중 \(saved)곡만 저장했습니다(나머지는 찾지 못함)." }
                else { message = nil }
                self?.multipeer.send(Packet(ack: AckMessage(command: .saveQueue, ok: saved > 0, message: message,
                                                            title: "\(PlaylistNaming.sanitized(r.name, fallback: "대기열")) (\(saved)곡)")))
            }
        case .suspendKeepAlive:
            let on = cmd.suspend ?? false
            guard BackgroundKeepAlive.suspended != on else { return }
            BackgroundKeepAlive.suspended = on
            BackgroundKeepAlive.shared.apply(enabled: BackgroundKeepAlive.isEnabled(isRemote: false))
            AppLog.shared.add("백그라운드", on ? "외장하드 재생 중 — 무음 오디오 유지를 잠시 끔(DAC 샘플레이트 보호)" : "Apple Music 으로 돌아옴 — 무음 오디오 유지를 다시 켬")
        case .setQueueOrder:
            guard let ids = cmd.queueIDs else { return }
            let ok = library.setQueueOrder(ids)
            multipeer.send(Packet(ack: AckMessage(command: .setQueueOrder, ok: ok,
                                                  message: ok ? nil : "대기열을 바꾸지 못했습니다(이 앱에서 시작한 재생이 아니거나 곡을 찾지 못함).",
                                                  title: nil)))
        case .requestLog:
            multipeer.send(Packet(log: Array(AppLog.shared.lines.suffix(80))))
        case .requestFavoriteSet:
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                let r = self.library.favoriteSongIDs()
                DispatchQueue.main.async {
                    self.multipeer.send(Packet(favoriteSet: FavoriteSetMessage(storeIDs: r.ids, playlistName: r.name,
                                                                                  itemIDs: r.items)))
                }
            }
        case .requestFavorite:
            if let f = cmd.favorite { performRequestFavorite(storeID: f.storeID, notifyRemote: true) }
        case .setFavorite:
            if let f = cmd.favorite, let wanted = f.loved { performSetFavorite(f, wanted: wanted, notifyRemote: true) }
        case .requestArtwork:
            if let id = cmd.artworkID, let d = wireArtwork.value(for: id) {
                multipeer.send(Packet(artwork: ArtworkMessage(id: id, jpeg: d)))
            }
        case .addToPlaylist:
            if let a = cmd.addToPlaylist {
                let label = [a.songTitle, a.playlistTitle].compactMap { $0 }.joined(separator: " → ")
                library.addToPlaylist(itemID: a.itemID, playlistID: a.playlistID, storeID: a.storeID) { [weak self] ok in
                    self?.multipeer.send(Packet(ack: AckMessage(
                        command: .addToPlaylist, ok: ok,
                        message: ok ? nil : "플레이리스트(스마트/구독 목록 등)에는 추가할 수 없을 수 있습니다.",
                        title: label.isEmpty ? nil : label)))
                }
            }
        }
    }

    // MARK: - 진행 위치 송신 (플레이어 측, 1초)
    private var positionTimer: Timer?

    private func startPositionUpdates() {
        stopPositionUpdates()
        guard role == .player else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.sendPosition() }
        RunLoop.main.add(t, forMode: .common)
        positionTimer = t
        sendPosition()
    }

    private func stopPositionUpdates() {
        positionTimer?.invalidate()
        positionTimer = nil
    }

    private func sendPosition() {
        guard role == .player else { return }
        let sp = MPMusicPlayerController.systemMusicPlayer
        guard let item = sp.nowPlayingItem else { return }
        let dur = item.playbackDuration
        guard dur > 0 else { return }
        let pos = PlaybackPosition(elapsed: sp.currentPlaybackTime,
                                   duration: dur,
                                   isPlaying: sp.playbackState == .playing)
        // 플레이어 자신의 진행바도 갱신(연결 여부와 무관하게 표시)
        playback = pos
        playbackReceivedAt = Date()
        // 리모컨이 연결돼 있으면 함께 전송
        if multipeer.isConnected {
            multipeer.send(Packet(position: pos), reliable: false)
        }
    }

    // MARK: - 곡정보 메타데이터/모드 보강 (플레이어 측)
    private static let releaseYearFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy"; return f
    }()

    /// 작곡가·앨범아티스트·발매일·반복/셔플 모드를 채운다(라이브러리 곡 한정).
    private func enrichNowPlaying(_ msg: NowPlayingMessage) -> NowPlayingMessage {
        var r = msg
        let sp = MPMusicPlayerController.systemMusicPlayer
        if let item = sp.nowPlayingItem {
            r.composer = item.composer
            r.albumArtist = item.albumArtist
            if let date = item.releaseDate {
                r.releaseDate = Self.releaseYearFormatter.string(from: date)
            }
            if let ly = item.lyrics, !ly.isEmpty { r.lyrics = ly }   // 내장 가사(있을 때만)
            // 같은 곡일 때만 라이브러리 ID 를 싣는다(Classical 등 다른 앱 재생 시 오표시 방지)
            if (item.title ?? "") == msg.title {
                if item.persistentID != 0 { r.itemID = String(item.persistentID) }
                if item.albumPersistentID != 0 { r.albumID = String(item.albumPersistentID) }
                if !item.playbackStoreID.isEmpty, item.playbackStoreID != "0" { r.storeID = item.playbackStoreID }
            }
        }
        // 재생 중일 때만 싣는다(멈춰 있으면 기본값이 나올 수 있어 표시하지 않음)
        r.output = msg.isPlaying ? Self.currentOutput() : nil
        r.repeatMode = Self.repeatCode(sp.repeatMode)
        r.shuffleMode = (sp.shuffleMode == .off) ? 0 : 1
        r.sourceApp = musicSource.rawValue   // 리모컨 외형 테마 전환용(Music/Classical)
        // 곡을 불러오는 동안의 임시 제목: 카탈로그 정보·앨범아트를 만들거나 고정하지 않고, 직전 곡의 앨범아트를 유지한다
        if PlaceholderTitle.isPlaceholder(msg.title) {
            r.catalog = nil
            r.artworkJPEG = lastRealArtwork
            return r
        }
        r.catalog = catalogByTrack.value(for: trackKey(msg))   // 카탈로그 정보가 캐시돼 있으면 함께 실어 보냄

        // 앨범아트 안정화: 곡별로 처음 확보한 아트를 고정해, 모든 메시지에 동일하게 싣는다(깜빡임 방지)
        let key = trackKey(msg)
        if let art = msg.artworkJPEG, !art.isEmpty, !artworkByTrack.contains(key) {
            artworkByTrack.set(art, for: key)
        }
        if let cached = artworkByTrack.value(for: key) { r.artworkJPEG = cached }
        if let art = r.artworkJPEG, !art.isEmpty { lastRealArtwork = art }
        return r
    }

    /// 임시 제목 동안 보여 줄 직전 곡의 앨범아트
    private var lastRealArtwork: Data?

    /// 아이패드의 현재 오디오 출력 경로 + 샘플레이트.
    /// 주의: Music 앱은 별도 프로세스라, 여기서 읽는 sampleRate 는 이 앱 오디오 세션 기준의 하드웨어 값이다.
    /// DAC 가 실제로 받는 곡별 포맷(예: 96kHz 하이레스)과 다를 수 있어 '참고값'으로 표시한다.
    private static func currentOutput() -> AudioOutputInfo {
        let session = AVAudioSession.sharedInstance()
        let port = session.currentRoute.outputs.first
        return AudioOutputInfo(portName: port?.portName,
                               portType: port?.portType.rawValue,
                               // 샘플레이트는 읽지 않는다: 이 앱의 오디오 세션은 비활성이라 FWPlayer 등이 마지막에 쓴 값(예: 96)이
                               // 그대로 남아, 실제 DAC 입력(44.1)과 달라진다. 틀린 숫자보다 비워 두는 편이 낫다 — 실제 값은 SACD 화면.
                               sampleRate: nil,
                               channels: port?.channels?.count)
    }

    /// 플레이어 → 리모컨: 곡 정보에서 앨범아트(수십~수백 KB)를 빼고 해시만 싣는다.
    /// 같은 곡의 반복 전송(볼륨 에코·버스트 재발행)이 작은 패킷이 되어 명령 응답이 밀리지 않는다.
    private func sendNowPlayingToRemote(_ np: NowPlayingMessage) {
        var wire = np
        if let art = np.artworkJPEG, !art.isEmpty {
            let id = Self.artworkHash(art)
            wireArtwork.set(art, for: id)
            wire.artworkID = id
            wire.artworkJPEG = nil
        }
        multipeer.send(Packet(nowPlaying: wire))
    }

    private static func artworkHash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// 리모컨: 캐시에 없는 앨범아트를 플레이어에 요청. 5초 안에 못 받으면 다음 곡 정보에서 다시 요청할 수 있게 푼다.
    private func requestArtwork(_ id: String) {
        guard !pendingArtwork.contains(id) else { return }
        pendingArtwork.insert(id)
        multipeer.send(Packet(command: CommandMessage(command: .requestArtwork, artworkID: id)))
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.pendingArtwork.remove(id)
        }
    }

    /// 1.5초·4초 뒤에 곡 정보를 다시 만들어(출력 샘플레이트를 새로 읽어) 보낸다. 새 예약이 오면 이전 예약은 무효.
    private func scheduleOutputRefresh() {
        guard role == .player else { return }
        let token = UUID()
        outputRefreshToken = token
        for delay in [1.5, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.outputRefreshToken == token, self.role == .player else { return }
                self.sendEnrichedNowPlaying()
            }
        }
    }

    /// 반복/셔플 토글 직후 즉시 갱신된 곡정보를 보낸다(MusicController 중복억제 우회).
    private func sendEnrichedNowPlaying() {
        guard let base = music.current else { return }
        let enriched = enrichNowPlaying(base)
        sendNowPlayingToRemote(enriched)
        DispatchQueue.main.async { self.nowPlaying = enriched }
    }

    /// 카탈로그(MusicKit/iTunes)에서 상세 정보 + (필요 시)앨범아트를 받아 화면·전송에 반영한다.
    private let catalogByTrack = BoundedCache<String, CatalogInfo>(capacity: 200)
    /// 곡별로 확정된 앨범아트(한 번 정해지면 고정 → 빠른 재전송 시 깜빡임 방지)
    private let artworkByTrack = BoundedCache<String, Data>(capacity: 40)
    private func trackKey(_ m: NowPlayingMessage) -> String { "\(m.title)|\(m.artist)".lowercased() }

    private func fetchCatalogInfo(for msg: NowPlayingMessage) {
        guard role == .player else { return }
        let title = msg.title, artist = msg.artist, album = msg.album
        guard !title.isEmpty, title != "재생 중인 곡 없음" else { return }
        // 곡을 불러오는 동안의 임시 제목("로드 중…")으로 검색하면 엉뚱한 앨범(Lorde 등)이 걸린다
        guard !PlaceholderTitle.isPlaceholder(title) else { return }
        let k = trackKey(msg)
        // 이미 카탈로그 정보가 있고 확정 아트도 있으면 다시 조회할 필요 없음
        if catalogByTrack.contains(k), artworkByTrack.contains(k) { return }

        CatalogArtworkFetcher.shared.lookup(title: title, artist: artist, album: album) { [weak self] result in
            guard let self else { return }
            guard self.nowPlaying?.title == title else { return }     // 그새 곡이 바뀌었으면 폐기
            if let info = result.info { self.catalogByTrack.set(info, for: k) }
            // 확정 아트가 아직 없을 때만 카탈로그 아트로 채운다(이후 고정)
            if !self.artworkByTrack.contains(k), let data = result.artwork, !data.isEmpty {
                self.artworkByTrack.set(data, for: k)
                self.updateAccent(from: data)
            }

            var updated = self.nowPlaying ?? msg
            if let cached = self.artworkByTrack.value(for: k) { updated.artworkJPEG = cached }
            if let info = result.info { updated.catalog = info }
            guard updated != self.nowPlaying else { return }
            self.nowPlaying = updated
            self.sendNowPlayingToRemote(updated)
        }
    }

    private static func nextRepeat(_ mode: MPMusicRepeatMode) -> MPMusicRepeatMode {
        switch mode {
        case .none: return .all
        case .all:  return .one
        default:    return .none   // .one, .default → 없음
        }
    }

    private static func repeatCode(_ mode: MPMusicRepeatMode) -> Int {
        switch mode {
        case .one: return 1
        case .all: return 2
        default:   return 0
        }
    }

    // MARK: - 포인트 컬러(앨범아트 → 액센트)
    private static let ciContext = CIContext(options: [.workingColorSpace: NSNull()])
    /// 같은 곡정보가 반복 수신될 때(볼륨 변경 등) 재계산을 피하기 위한 캐시
    private var lastArtwork: Data?

    /// 앨범아트의 평균색을 구해 채도/밝기를 보정한 포인트 컬러로 갱신. 아트 없으면 흰색.
    func updateAccent(from data: Data?) {
        guard data != lastArtwork else { return }   // 아트가 그대로면 스킵
        lastArtwork = data
        let color = data.flatMap { Self.dominantColor(from: $0) } ?? .white
        withAnimation(.easeInOut(duration: 0.5)) { accent = color }
    }

    /// CIAreaAverage 로 대표색을 뽑고, 너무 칙칙하지 않도록 HSB 보정
    private static func dominantColor(from data: Data) -> Color? {
        guard let ui = UIImage(data: data), let cg = ui.cgImage else { return nil }
        let input = CIImage(cgImage: cg)
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input,
            kCIInputExtentKey: CIVector(cgRect: input.extent)
        ])
        guard let output = filter?.outputImage else { return nil }

        var px = [UInt8](repeating: 0, count: 4)
        ciContext.render(output, toBitmap: &px, rowBytes: 4,
                         bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                         format: .RGBA8, colorSpace: nil)

        let base = UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255,
                           blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        // 어두운 배경에서 또렷하게 보이도록 채도·밝기 하한 보정
        s = min(1, max(s, 0.55))
        b = min(1, max(b, 0.75))
        return Color(hue: Double(h), saturation: Double(s), brightness: Double(b))
    }
}
