import Foundation
import Network
import CryptoKit

/// 같은 LAN 에서 아이폰 ↔ 아이패드를 직접 잇는 TCP 전송 (Network.framework).
///
/// Multipeer 보다 지연이 낮고 안정적이라 가능할 때 우선 사용하고, 안 되면 Multipeer 가 그대로 폴백한다.
/// - 탐색: Bonjour(`_phonetopad._tcp`). 플레이어가 광고하고 리모컨이 찾는다. TXT 의 PIN 해시로 같은 PIN 끼리만 연결.
/// - 보안: PIN 에서 파생한 키로 모든 프레임을 AES-GCM 암호화/인증. 복호화에 실패하면(=PIN 불일치) 즉시 끊는다.
/// - 프레임: [4바이트 길이][AES-GCM combined]. 평문 첫 바이트 = 1(hello) / 2(데이터).
/// - 모든 콜백은 메인 큐에서 호출된다.
final class LANTransport {
    static let serviceType = "_phonetopad._tcp"
    private static let maxFrame = 16 * 1024 * 1024
    private static let tagHello: UInt8 = 1
    private static let tagData: UInt8 = 2

    /// 상대와 인증까지 끝나 데이터를 주고받을 수 있게 됨
    var onReady: ((String) -> Void)?
    /// 연결이 끊김
    var onClosed: (() -> Void)?
    var onData: ((Data) -> Void)?

    private(set) var isReady = false
    private(set) var peerName: String?

    private var role: DeviceRole = .unset
    private var deviceName = ""
    private var key = SymmetricKey(size: .bits256)
    private var token = ""

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var reconnectScheduled = false
    private var generation = 0     // start/stop 마다 올려, 이전 세대의 늦은 콜백을 무시한다

    // MARK: - 시작/정지

    func start(role: DeviceRole, code: String, deviceName: String) {
        stop()
        guard role != .unset else { return }
        self.role = role
        self.deviceName = deviceName
        deriveKey(code: code)
        generation += 1
        switch role {
        case .player: startListening()
        case .remote: startBrowsing()
        case .unset:  break
        }
    }

    func stop() {
        generation += 1
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        let wasReady = isReady
        connection?.cancel(); connection = nil
        isReady = false
        peerName = nil
        reconnectScheduled = false
        role = .unset
        if wasReady { onClosed?() }
    }

    /// 다시 검색: 연결과 탐색을 새로 시작
    func restart() {
        guard role != .unset else { return }
        let r = role, name = deviceName
        let code = lastCode
        start(role: r, code: code, deviceName: name)
    }

    /// 포그라운드 복귀 등: 끊겨 있으면 다시 시도
    func wakeUp() {
        guard role != .unset, !isReady else { return }
        switch role {
        case .player: if listener == nil { startListening() }
        case .remote:
            if browser == nil { startBrowsing() } else { tryConnectFromResults() }
        case .unset: break
        }
    }

    private var lastCode = ""

    private func deriveKey(code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        lastCode = code
        // PIN 무차별 대입을 조금이라도 어렵게 하려고 SHA256 을 반복(키 늘이기)
        var digest = Data(SHA256.hash(data: Data("ptp-lan-v1:\(trimmed)".utf8)))
        for _ in 0..<20_000 { digest = Data(SHA256.hash(data: digest)) }
        key = SymmetricKey(data: digest)
        let id = SHA256.hash(data: Data("ptp-lan-id:\(trimmed)".utf8))
        token = String(id.map { String(format: "%02x", $0) }.joined().prefix(12))
    }

    private static func makeParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true                 // 작은 패킷(재생/볼륨)을 모아 보내지 않고 즉시 전송
        tcp.enableKeepalive = true         // 끊김을 빨리 감지
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let p = NWParameters(tls: nil, tcp: tcp)
        p.includePeerToPeer = false        // 같은 공유기(Wi-Fi/유선) 경로만. AWDL 을 쓰지 않아 지연 변동이 작다.
        return p
    }

    // MARK: - 플레이어: 광고 + 수락

    private func startListening() {
        let gen = generation
        do {
            let l = try NWListener(using: Self.makeParameters())
            // Bonjour 이름은 63바이트 제한 — 기기 이름(한글 등)을 쓰지 않고 ASCII 로만 만든다.
            l.service = NWListener.Service(name: "PhoneToPad-\(UUID().uuidString.prefix(8))",
                                           type: Self.serviceType,
                                           txtRecord: NWTXTRecord(["t": token]))
            l.newConnectionHandler = { [weak self] conn in
                guard let self, gen == self.generation else { conn.cancel(); return }
                self.accept(conn)
            }
            l.stateUpdateHandler = { [weak self] state in
                guard let self, gen == self.generation else { return }
                if case .failed = state {
                    self.listener?.cancel(); self.listener = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        guard let self, gen == self.generation, self.listener == nil else { return }
                        self.startListening()
                    }
                }
            }
            listener = l
            l.start(queue: .main)
        } catch {
            print("[LAN] listener 시작 실패: \(error)")
        }
    }

    private func accept(_ conn: NWConnection) {
        // 리모컨이 다시 붙으면 이전 연결은 버린다
        if let old = connection { drop(old, notify: true) }
        adopt(conn)
        conn.start(queue: .main)
        armHelloTimeout(conn)
    }

    // MARK: - 리모컨: 탐색 + 접속

    private func startBrowsing() {
        let gen = generation
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil),
                          using: Self.makeParameters())
        b.browseResultsChangedHandler = { [weak self] _, _ in
            guard let self, gen == self.generation else { return }
            self.tryConnectFromResults()
        }
        b.stateUpdateHandler = { [weak self] state in
            guard let self, gen == self.generation else { return }
            if case .failed = state {
                self.browser?.cancel(); self.browser = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    guard let self, gen == self.generation, self.browser == nil else { return }
                    self.startBrowsing()
                }
            }
        }
        browser = b
        b.start(queue: .main)
    }

    private func tryConnectFromResults() {
        guard role == .remote, connection == nil, let browser else { return }
        for r in browser.browseResults {
            guard case .bonjour(let txt) = r.metadata, txt.dictionary["t"] == token else { continue }
            let conn = NWConnection(to: r.endpoint, using: Self.makeParameters())
            adopt(conn)
            conn.start(queue: .main)
            armHelloTimeout(conn)
            return
        }
    }

    private func scheduleReconnect() {
        guard role == .remote, !reconnectScheduled else { return }
        reconnectScheduled = true
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.reconnectScheduled = false
            self.tryConnectFromResults()
        }
    }

    // MARK: - 연결 공통

    private func adopt(_ conn: NWConnection) {
        connection = conn
        let gen = generation
        conn.stateUpdateHandler = { [weak self, weak conn] state in
            guard let self, let conn, gen == self.generation, conn === self.connection else { return }
            switch state {
            case .ready:
                if self.role == .remote { self.sendFrame(tag: Self.tagHello, payload: Data(self.deviceName.utf8), on: conn) }
                self.receiveFrame(on: conn)
            case .failed, .cancelled:
                self.drop(conn, notify: true)
            default:
                break
            }
        }
    }

    /// 5초 안에 인증(hello 교환)이 끝나지 않으면 끊는다(PIN 불일치·무응답).
    private func armHelloTimeout(_ conn: NWConnection) {
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak conn] in
            guard let self, let conn, gen == self.generation,
                  conn === self.connection, !self.isReady else { return }
            self.drop(conn, notify: true)
        }
    }

    private func drop(_ conn: NWConnection, notify: Bool) {
        conn.stateUpdateHandler = nil
        conn.cancel()
        guard conn === connection else { return }
        connection = nil
        let wasReady = isReady
        isReady = false
        peerName = nil
        if wasReady && notify { onClosed?() }
        scheduleReconnect()
    }

    // MARK: - 송수신

    /// LAN 연결이 준비돼 있으면 보내고 true, 아니면 false(호출자가 Multipeer 로 폴백).
    func send(_ data: Data) -> Bool {
        guard isReady, let conn = connection else { return false }
        sendFrame(tag: Self.tagData, payload: data, on: conn)
        return true
    }

    private func sendFrame(tag: UInt8, payload: Data, on conn: NWConnection) {
        var plain = Data([tag])
        plain.append(payload)
        guard let sealed = try? AES.GCM.seal(plain, using: key).combined else { return }
        var n = UInt32(sealed.count).bigEndian
        var frame = Data(bytes: &n, count: 4)
        frame.append(sealed)
        conn.send(content: frame, completion: .contentProcessed { [weak self, weak conn] error in
            if error != nil, let self, let conn { self.drop(conn, notify: true) }
        })
    }

    private func receiveFrame(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self, weak conn] head, _, _, error in
            guard let self, let conn, conn === self.connection else { return }
            guard error == nil, let head, head.count == 4 else { self.drop(conn, notify: true); return }
            let len = Int(head.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
            guard len > 28, len <= Self.maxFrame else { self.drop(conn, notify: true); return }
            conn.receive(minimumIncompleteLength: len, maximumLength: len) { [weak self, weak conn] body, _, _, error in
                guard let self, let conn, conn === self.connection else { return }
                guard error == nil, let body, body.count == len, self.handleFrame(body, on: conn) else {
                    self.drop(conn, notify: true); return
                }
                self.receiveFrame(on: conn)
            }
        }
    }

    /// false 면 연결을 끊는다(복호화 실패 = PIN 불일치/변조, 프로토콜 위반).
    private func handleFrame(_ body: Data, on conn: NWConnection) -> Bool {
        guard let box = try? AES.GCM.SealedBox(combined: body),
              let plain = try? AES.GCM.open(box, using: key),
              let tag = plain.first else { return false }
        let payload = Data(plain.dropFirst())
        switch tag {
        case Self.tagHello:
            guard !isReady else { return true }
            let name = String(decoding: payload, as: UTF8.self)
            isReady = true
            peerName = name.isEmpty ? "상대 기기" : name
            if role == .player { sendFrame(tag: Self.tagHello, payload: Data(deviceName.utf8), on: conn) }
            onReady?(peerName ?? "상대 기기")
            return true
        case Self.tagData:
            guard isReady else { return false }
            onData?(payload)
            return true
        default:
            return false
        }
    }
}
