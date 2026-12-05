import Foundation
import Network
import Combine
import Security

// 아이패드의 FWPlayer(외장하드·파일 재생 앱)를 찾아 연결하고 조종한다.
// FWPlayerRemote 의 RemoteBrowser · RemoteSession · PairedPINStore 를 PhoneToPad 용으로 하나로 합친 것:
// 같은 와이파이의 `_fwplayer._tcp` 를 찾고, PIN 으로 인증하고(한 번 맞으면 키체인에 저장), 상태를 받고, 명령을 보낸다.
// 화면(재생 화면·미니 플레이어)은 PhoneToPad 의 것을 그대로 쓰므로, 여기서는 연결과 데이터만 다룬다.
// AppModel 이 MainActor 가 아니라서 이 클래스도 MainActor 로 표시하지 않고, 모든 상태 변경을 메인 스레드에서 한다.

struct FWDiscoveredPlayer: Identifiable, Hashable {
    let name: String
    let endpoint: NWEndpoint
    var id: String { name }

    static func == (lhs: FWDiscoveredPlayer, rhs: FWDiscoveredPlayer) -> Bool { lhs.endpoint == rhs.endpoint }
    func hash(into hasher: inout Hasher) { hasher.combine(endpoint) }
}

final class FWPlayerClient: ObservableObject {
    enum Status: Equatable {
        case idle                 // 찾기를 시작하지 않음(리모컨 역할이 아님)
        case searching            // 같은 와이파이에서 찾는 중
        case connecting
        case awaitingPIN
        case authenticating
        case connected
        case failed(String)

        var text: String {
            switch self {
            case .idle: return "사용 안 함"
            case .searching: return "아이패드의 FWPlayer를 찾는 중…"
            case .connecting: return "FWPlayer에 연결 중…"
            case .awaitingPIN: return "PIN 입력이 필요합니다"
            case .authenticating: return "PIN 확인 중…"
            case .connected: return "연결됨"
            case .failed(let why): return "연결 실패 — \(why)"
            }
        }
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var players: [FWDiscoveredPlayer] = []
    @Published private(set) var playerName: String?
    @Published private(set) var needsPINEntry = false
    @Published private(set) var authError: String?
    @Published private(set) var state: FWPlaybackState?
    @Published private(set) var library: FWRemoteLibrary?
    @Published private(set) var listings: [String: FWRemoteListing] = [:]
    /// 곡별 앨범아트(JPEG). 플레이어가 상태와 따로 보내 준다.
    @Published private(set) var artworkByTrack: [String: Data] = [:]
    @Published private(set) var catalogByTrack: [String: FWRemoteCatalogInfo] = [:]

    var isConnected: Bool { status == .connected }
    var isPlaying: Bool { state?.isPlaying ?? false }

    /// 마지막으로 연결한 플레이어 이름(여럿이 보일 때 우선 연결)
    private static let lastPlayerKey = "fwplayer.lastPlayer"

    private var browser: NWBrowser?
    private let browserQueue = DispatchQueue(label: "phonetopad.fwbrowser")
    private var endpoint: NWEndpoint?
    private var link: FWLink?
    private var pendingPIN: String?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectDelay: TimeInterval = 1
    private var staleMonitorTask: Task<Void, Never>?
    private var connectWatchdogTask: Task<Void, Never>?
    private var lastMessageDate = Date()
    private var isBackgrounded = false
    private var started = false

    // MARK: - 시작 · 중지

    /// 리모컨 역할이 시작되면 호출: 같은 와이파이에서 FWPlayer 를 찾아 자동 연결한다.
    func start() {
        guard !started else { return }
        started = true
        status = .searching
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: fwRemoteServiceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { r -> FWDiscoveredPlayer? in
                guard case let .service(name, _, _, _) = r.endpoint else { return nil }
                return FWDiscoveredPlayer(name: name, endpoint: r.endpoint)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            DispatchQueue.main.async { self?.playersFound(found) }
        }
        browser.stateUpdateHandler = { state in
            if case .failed(let error) = state { AppLog.shared.add("FWPlayer", "찾기 실패 — \(error)") }
        }
        browser.start(queue: browserQueue)
        self.browser = browser
        AppLog.shared.add("FWPlayer", "FWPlayer 찾기 시작")
    }

    /// 역할을 바꾸거나 앱을 끝낼 때: 찾기와 연결을 모두 멈춘다(저장한 PIN 은 남긴다).
    func stop() {
        started = false
        browser?.cancel()
        browser = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        teardown()
        players = []
        endpoint = nil
        resetCachedData()
        status = .idle
        needsPINEntry = false
    }

    /// 찾기를 처음부터 다시(연결이 안 될 때 수동으로)
    func rescan() {
        guard started else { return }
        stop()
        start()
    }

    // MARK: - 찾은 플레이어

    private func playersFound(_ found: [FWDiscoveredPlayer]) {
        players = found
        guard started else { return }
        if let current = endpoint, found.contains(where: { $0.endpoint == current }) { return }   // 이미 그 플레이어
        // 연결할 플레이어: 마지막에 쓴 것, 없으면 하나뿐일 때 그것
        let last = UserDefaults.standard.string(forKey: Self.lastPlayerKey)
        let choice = found.first { $0.name == last } ?? (found.count == 1 ? found.first : nil)
        if let choice { connect(to: choice) } else if found.isEmpty, !isConnected { status = .searching }
    }

    /// 지정한 플레이어에 연결한다(여럿이 보일 때 사용자가 고른 경우 포함).
    func connect(to player: FWDiscoveredPlayer) {
        UserDefaults.standard.set(player.name, forKey: Self.lastPlayerKey)
        playerName = player.name
        endpoint = player.endpoint
        reconnectDelay = 1
        connect()
    }

    // MARK: - 연결

    private static var tcpParameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 4
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        return NWParameters(tls: nil, tcp: tcp)
    }

    private func connect() {
        guard let endpoint, started else { return }
        teardown()
        resetCachedData()
        status = .connecting
        authError = nil
        needsPINEntry = false
        AppLog.shared.add("FWPlayer", "연결 중 — \(playerName ?? "")")
        let connection = NWConnection(to: endpoint, using: Self.tcpParameters)
        let link = FWLink(connection: connection)
        link.onStateChange = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.reconnectTask?.cancel()
                self.reconnectTask = nil
                self.connectWatchdogTask?.cancel()
                self.connectWatchdogTask = nil
                self.reconnectDelay = 1
            case .waiting:
                // 백그라운드에서 돌아온 직후 같은 때: 실패로 끝내지 않고 다시 시도한다
                self.status = .connecting
                self.scheduleReconnect()
            case .failed(let error):
                AppLog.shared.add("FWPlayer", "연결 끊김 — \(error)")
                self.teardown()
                self.status = .connecting
                self.scheduleReconnect()
            case .cancelled:
                if self.status != .idle { self.status = .connecting }
                self.reconnectIfNeeded()
            default:
                break
            }
        }
        link.onMessage = { [weak self] message in self?.handle(message) }
        self.link = link
        lastMessageDate = Date()
        link.start()
        startStaleMonitor()
        startConnectWatchdog()
    }

    /// 6초 안에 TCP 가 안 올라오면(도달할 수 없는 주소로 멈춘 경우 등) 새로 시도한다
    private func startConnectWatchdog() {
        connectWatchdogTask?.cancel()
        connectWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            await MainActor.run {
                guard let self, self.status == .connecting, !self.isBackgrounded else { return }
                self.reconnect()
            }
        }
    }

    /// 플레이어는 2초마다 상태를 보내므로 5초 넘게 아무것도 안 오면 받는 쪽이 죽은 연결이다 — 다시 연결한다
    private func startStaleMonitor() {
        staleMonitorTask?.cancel()
        staleMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let stale: Bool = await MainActor.run {
                    guard let self, self.status == .connected, !self.isBackgrounded else { return false }
                    return Date().timeIntervalSince(self.lastMessageDate) > 5
                }
                if stale {
                    await MainActor.run { self?.reconnect() }
                    return
                }
            }
        }
    }

    func reconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectDelay = 1
        connect()
    }

    private func scheduleReconnect() {
        guard started, !isBackgrounded, reconnectTask == nil else { return }
        let delay = reconnectDelay
        reconnectDelay = min(reconnectDelay * 2, 8)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            await MainActor.run {
                guard let self, !Task.isCancelled else { return }
                self.reconnectTask = nil
                guard !self.isBackgrounded, self.status != .connected else { return }
                self.connect()
            }
        }
    }

    private func reconnectIfNeeded() {
        guard started, !isBackgrounded, link == nil else { return }
        scheduleReconnect()
    }

    /// 앱이 다시 앞으로 오면: 백그라운드에서 소켓이 끊겼을 수 있으니 새로 연결한다
    func appDidBecomeActive() {
        isBackgrounded = false
        guard started else { return }
        if endpoint != nil { reconnect() }
    }

    /// 앱이 뒤로 가면: 반쯤 죽은 연결을 두지 않도록 깨끗이 끊는다(마지막 상태는 화면에 남는다)
    func appDidEnterBackground() {
        isBackgrounded = true
        reconnectTask?.cancel()
        reconnectTask = nil
        teardown()
    }

    private func teardown() {
        staleMonitorTask?.cancel()
        staleMonitorTask = nil
        connectWatchdogTask?.cancel()
        connectWatchdogTask = nil
        // 옛 연결의 콜백이 새 연결 상태를 덮어쓰지 않도록 먼저 떼어 낸다
        link?.onStateChange = nil
        link?.onMessage = nil
        link?.cancel()
        link = nil
    }

    private func resetCachedData() {
        state = nil
        library = nil
        listings = [:]
        artworkByTrack = [:]
        catalogByTrack = [:]
    }

    // MARK: - PIN

    func authenticate(with pin: String) {
        guard link != nil else { return }
        authError = nil
        pendingPIN = pin
        status = .authenticating
        send(.authenticate(pin: pin))
    }

    func forgetPIN() {
        guard let id = playerName else { return }
        FWPINStore.remove(for: id)
    }

    // MARK: - 받은 메시지

    private func handle(_ message: FWRemoteMessage) {
        lastMessageDate = Date()
        switch message {
        case .pairingRequired(let pairing):
            playerName = pairing.deviceName
            authError = nil
            if let id = playerName, let saved = FWPINStore.pin(for: id) {
                needsPINEntry = false
                authenticate(with: saved)
            } else {
                needsPINEntry = true
                status = .awaitingPIN
                AppLog.shared.add("FWPlayer", "PIN 입력 필요")
            }
        case .authResult(let result):
            if result.success {
                if let pin = pendingPIN, let id = playerName {
                    FWPINStore.save(pin, for: id)
                }
                pendingPIN = nil
                authError = nil
                needsPINEntry = false
                status = .connected
                AppLog.shared.add("FWPlayer", "연결됨 — \(playerName ?? "")")
                send(.requestLibrary)
            } else {
                pendingPIN = nil
                if let id = playerName { FWPINStore.remove(for: id) }
                authError = result.message ?? "PIN 이 맞지 않습니다."
                needsPINEntry = true
                status = .awaitingPIN
                AppLog.shared.add("FWPlayer", "PIN 거부 — \(authError ?? "")")
            }
        case .state(let s):
            guard status == .connected || status == .authenticating else { return }
            state = s
        case .library(let lib):
            guard status == .connected else { return }
            library = lib
        case .listing(let listing):
            guard status == .connected else { return }
            listings[Self.key(listing.sourceID, listing.path)] = listing
        case .artwork(let art):
            guard status == .connected, let data = Data(base64Encoded: art.jpegBase64) else { return }
            if artworkByTrack.count > 16 { artworkByTrack.removeAll() }
            artworkByTrack[art.trackID] = data
        case .catalogInfo(let info):
            guard status == .connected else { return }
            if catalogByTrack.count > 32 { catalogByTrack.removeAll() }
            catalogByTrack[info.trackID] = info
        case .searchResults, .command:
            break
        }
    }

    // MARK: - 명령

    func send(_ command: FWRemoteCommand) {
        guard let link else { return }
        switch command {
        case .authenticate:
            guard status == .awaitingPIN || status == .authenticating else { return }
        default:
            guard status == .connected else { return }
        }
        link.send(.command(command))
    }

    func togglePlayPause() { send(.togglePlayPause) }
    func play() { send(.play) }
    func pause() { send(.pause) }
    func next() { send(.next) }
    func previous() { send(.previous) }
    func seek(to time: TimeInterval) { send(.seek(time: max(0, time))) }
    func toggleShuffle() { send(.toggleShuffle) }
    func cycleRepeat() { send(.cycleRepeat) }
    func setVolume(_ volume: Double) { send(.setVolume(volume: min(max(0, volume), 1))) }
    func requestState() { send(.requestState) }
    func requestLibrary() { send(.requestLibrary) }

    func browse(sourceID: String, path: String) {
        listings.removeValue(forKey: Self.key(sourceID, path))
        send(.browse(sourceID: sourceID, path: path))
    }

    func setQueue(_ tracks: [FWRemoteQueueTrack], startAt: Int, playlistID: String? = nil) {
        send(.setQueue(tracks: tracks, startAt: startAt, playlistID: playlistID))
    }
    func enqueue(_ tracks: [FWRemoteQueueTrack]) { send(.enqueue(tracks: tracks)) }
    func playNext(_ tracks: [FWRemoteQueueTrack]) { send(.playNext(tracks: tracks)) }
    func playFolder(sourceID: String, path: String, recursive: Bool = true) {
        send(.playFolder(sourceID: sourceID, path: path, recursive: recursive))
    }
    func removeFromQueue(at indices: [Int]) { send(.removeFromQueue(at: indices)) }
    func moveQueue(from indices: [Int], to destination: Int) { send(.moveQueue(from: indices, to: destination)) }
    func clearQueue() { send(.clearQueue) }
    func playIndex(_ index: Int) { send(.playIndex(index: index)) }

    func listing(sourceID: String, path: String) -> FWRemoteListing? {
        listings[Self.key(sourceID, path)]
    }

    static func key(_ sourceID: String, _ path: String) -> String { sourceID + "\n" + path }

    /// 플레이어가 알려 준 프로토콜 버전이 이 앱과 다르면 안내문
    var protocolNote: String? {
        guard let v = state?.protocolVersion, v != fwRemoteProtocolVersion else { return nil }
        return v < fwRemoteProtocolVersion
            ? "FWPlayer 가 예전 버전입니다(프로토콜 \(v), 이 앱은 \(fwRemoteProtocolVersion)). 일부 기능이 동작하지 않을 수 있습니다."
            : "FWPlayer 가 이 앱보다 새 버전입니다(프로토콜 \(v), 이 앱은 \(fwRemoteProtocolVersion)). PhoneToPad 를 갱신해야 할 수 있습니다."
    }

    /// 지금 재생 중인 곡
    var currentTrack: FWRemoteTrack? {
        guard let state, let i = state.currentIndex, state.queue.indices.contains(i) else { return nil }
        return state.queue[i]
    }
}

/// FWPlayer 별로 맞았던 PIN 을 키체인에 저장한다(한 번만 입력하면 되도록).
enum FWPINStore {
    private static let service = "com.mrnoh99.phonetopad.fwplayer.pin"

    private static func query(for id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id]
    }

    static func pin(for id: String) -> String? {
        var q = query(for: id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ pin: String, for id: String) {
        guard let data = pin.data(using: .utf8) else { return }
        let update = [kSecValueData as String: data] as CFDictionary
        if SecItemUpdate(query(for: id) as CFDictionary, update) == errSecItemNotFound {
            var add = query(for: id)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func remove(for id: String) {
        SecItemDelete(query(for: id) as CFDictionary)
    }
}
