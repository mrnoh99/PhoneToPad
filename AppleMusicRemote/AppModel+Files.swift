import SwiftUI

// 외장하드(파일) 재생 연동 — 아이패드의 FWPlayer 를 PhoneToPad 의 같은 화면에서 쓰게 하는 부분.
// 원칙: PhoneToPad 의 화면·동작이 기준이다. FWPlayer 의 상태를 PhoneToPad 가 이미 쓰는 구조(NowPlayingMessage, PlaybackPosition)로
// 바꿔 넣으므로 미니 플레이어·재생 화면·버튼은 새로 만들지 않고 그대로 쓰며, 버튼 명령만 지금 재생 중인 엔진으로 보낸다.
extension AppModel {

    // MARK: - 상태 → 화면

    /// FWPlayer 상태가 바뀌었을 때. 파일 쪽이 실제로 재생 중이면(아이패드에서 직접 시작한 경우 포함) 화면을 파일로 전환한다.
    func fwStateChanged() {
        guard role == .remote, let st = fw.state else { return }
        if st.isPlaying, activeEngine != .files, Date() >= engineGuardUntil {
            activeEngine = .files
            AppLog.shared.add("엔진", "파일 재생 감지 — 화면을 외장하드(FWPlayer)로 전환")
        }
        applyFilesNowPlayingIfActive()
    }

    /// 파일 재생 중일 때 FWPlayer 의 곡·위치를 지금 곡 정보로 넣는다.
    func applyFilesNowPlayingIfActive() {
        guard role == .remote, activeEngine == .files, let st = fw.state,
              let index = st.currentIndex, st.queue.indices.contains(index) else { return }
        let track = st.queue[index]
        guard var np = FWMapping.nowPlaying(from: st, artwork: fw.artworkByTrack[track.id],
                                            catalog: fw.catalogByTrack[track.id]) else { return }
        if Date() < optimisticPlayUntil { np.isPlaying = optimisticPlaying }
        lastNowPlayingAt = Date()
        if np != nowPlaying {
            nowPlaying = np
            updateAccent(from: np.artworkJPEG)
            updateLyrics(for: np)
        }
        if var pos = FWMapping.position(from: st) {
            if Date() < optimisticPlayUntil { pos.isPlaying = optimisticPlaying }
            playback = pos
            playbackReceivedAt = Date()
        }
        awaitingPlayback = false
    }

    /// 지금 조종 중인 엔진과 연결돼 있는지(버튼 활성 여부). 파일 재생 중이면 FWPlayer, 아니면 아이패드 PhoneToPad.
    func engineConnected(_ net: MultipeerService) -> Bool {
        activeEngine == .files ? fw.isConnected : net.isConnected
    }

    // MARK: - 버튼 명령 → 파일 엔진

    /// 파일 재생 중에 재생 관련 명령을 FWPlayer 로 보낸다. 처리했으면 true(아이패드 PhoneToPad 로는 보내지 않는다).
    func routeToFiles(_ c: RemoteCommand) -> Bool {
        switch c {
        case .play, .pause, .playPause, .next, .prev, .toggleShuffle, .toggleRepeat, .volumeUp, .volumeDown:
            guard requireConnection() else { return true }
            Haptics.light()
            switch c {
            case .play: fw.play()
            case .pause: fw.pause()
            case .playPause: fw.togglePlayPause()
            case .next: fw.next()
            case .prev: fw.previous()
            case .toggleShuffle: fw.toggleShuffle()
            case .toggleRepeat: fw.cycleRepeat()
            case .volumeUp: fw.setVolume((fw.state?.volume ?? 1) + 0.0625)
            case .volumeDown: fw.setVolume((fw.state?.volume ?? 1) - 0.0625)
            default: break
            }
            return true
        case .syncNowPlaying:
            if fw.isConnected { fw.requestState() }
            return true
        case .requestQueue:
            return true   // 파일 대기열은 FWPlayer 상태에 이미 들어 있다
        default:
            return false
        }
    }

    // MARK: - 엔진 전환(리모컨이 두 앱 사이를 조율)

    /// 외장하드 재생을 시작하기 전: Apple Music 이 재생 중이면 멈추고 화면을 파일로 바꾼다.
    /// 두 앱은 같은 USB DAC 로 동시에 소리를 낼 수 없다.
    /// 엔진이 Apple Music 에서 파일로 막 바뀌었으면 true — 아이패드 PhoneToPad 가 무음 오디오를 끌 시간을 주려고 호출한 쪽이 잠시 기다린다.
    @discardableResult
    func prepareFilesEngine() -> Bool {
        let switched = activeEngine != .files
        engineGuardUntil = Date().addingTimeInterval(3)
        if activeEngine == .appleMusic, nowPlaying?.isPlaying == true, multipeer.isConnected {
            multipeer.send(Packet(command: CommandMessage(command: .pause)))
            AppLog.shared.add("엔진", "Apple Music 일시정지 후 외장하드 재생")
        }
        activeEngine = .files
        return switched
    }

    /// 리모컨: 지금 엔진에 맞게 아이패드 PhoneToPad 의 무음 오디오(백그라운드 유지)를 끄거나 켠다.
    /// 외장하드(FWPlayer) 재생 중에는 끈다 — 켜 두면 아이패드 출력이 44.1 kHz 에 묶여 하이레조를 못 낸다.
    func sendKeepAliveSuspension() {
        guard role == .remote, multipeer.isConnected else { return }
        multipeer.send(Packet(command: CommandMessage(command: .suspendKeepAlive, suspend: activeEngine == .files)))
    }

    /// Apple Music 재생을 시작하기 전: 파일 재생 중이면 FWPlayer 를 멈추고 화면을 Apple Music 으로 되돌린다.
    func prepareAppleMusicEngine() {
        guard role == .remote, activeEngine == .files else { return }
        engineGuardUntil = Date().addingTimeInterval(3)
        if fw.isConnected, fw.isPlaying {
            fw.pause()
            AppLog.shared.add("엔진", "외장하드 일시정지 후 Apple Music 재생")
        }
        activeEngine = .appleMusic
    }

    // MARK: - 파일 재생 · 대기열

    /// 곡들로 파일 대기열을 만들고 startAt 번째부터 재생한다.
    func playFiles(_ tracks: [FWRemoteQueueTrack], startAt: Int, playlistID: String? = nil) {
        guard !tracks.isEmpty else { return }
        guard fw.isConnected else {
            showToast("⚠️ 아이패드의 FWPlayer와 연결되어 있지 않습니다. 아이패드에서 FWPlayer를 켜 주세요")
            return
        }
        Haptics.light()
        let wait = prepareFilesEngine() ? 0.7 : 0   // 엔진이 막 바뀌었으면 아이패드가 무음 오디오를 끌 때까지 잠깐 기다린다
        let start = min(max(0, startAt), tracks.count - 1)
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.fw.setQueue(tracks, startAt: start, playlistID: playlistID) }
        } else {
            fw.setQueue(tracks, startAt: start, playlistID: playlistID)
        }
        withAnimation { showNowPlaying = true }   // 곡을 고르면 Now Playing 을 연다(다른 목록과 같은 동작)
    }

    func playFolderFiles(sourceID: String, path: String) {
        guard fw.isConnected else {
            showToast("⚠️ 아이패드의 FWPlayer와 연결되어 있지 않습니다. 아이패드에서 FWPlayer를 켜 주세요")
            return
        }
        Haptics.light()
        let wait = prepareFilesEngine() ? 0.7 : 0
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.fw.playFolder(sourceID: sourceID, path: path) }
        } else {
            fw.playFolder(sourceID: sourceID, path: path)
        }
        withAnimation { showNowPlaying = true }
    }

    /// 다음에 재생 / 대기열에 추가(파일).
    func queueFiles(_ tracks: [FWRemoteQueueTrack], next: Bool, label: String) {
        guard fw.isConnected else {
            showToast("⚠️ 아이패드의 FWPlayer와 연결되어 있지 않습니다")
            return
        }
        next ? fw.playNext(tracks) : fw.enqueue(tracks)
        showToast((next ? "다음에 재생: " : "대기열에 추가: ") + label)
        Haptics.success()
    }

    /// 파일 곡을 FWPlayer 플레이리스트에 추가
    func addFilesToPlaylist(_ playlist: FWRemotePlaylist, tracks: [FWRemoteQueueTrack]) {
        guard fw.isConnected else {
            showToast("⚠️ 아이패드의 FWPlayer와 연결되어 있지 않습니다")
            return
        }
        fw.addToPlaylist(playlist.id, tracks: tracks)
        showToast("플레이리스트에 추가: \(playlist.name)")
        Haptics.success()
    }

    /// 새 FWPlayer 플레이리스트를 만들어 곡을 넣는다
    func createFilesPlaylist(name: String, tracks: [FWRemoteQueueTrack]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard fw.isConnected else {
            showToast("⚠️ 아이패드의 FWPlayer와 연결되어 있지 않습니다")
            return
        }
        fw.createPlaylist(name: name, tracks: tracks)
        showToast("새 플레이리스트: \(name)")
        Haptics.success()
    }

    // MARK: - 아이패드(플레이어): 같은 기기의 FWPlayer 지켜보기

    /// FWPlayer 의 고정 PIN(FWPlayer RemoteControlServer.fixedPIN 과 같다). 같은 기기에서 지켜볼 때만 자동 인증에 쓴다.
    private static let fwFixedPIN = "4822"

    /// 아이패드에서 PhoneToPad 가 같은 기기의 FWPlayer 에 붙어 재생·로딩 상태만 지켜본다.
    /// FWPlayer 를 직접 눌러도 무음 오디오(백그라운드 유지)가 출력 샘플레이트를 붙잡지 않게 하려는 것이다.
    func startFilesMonitor() {
        guard role == .player else { return }
        fw.monitorPlayerName = UIDevice.current.name
        fw.autoPIN = Self.fwFixedPIN
        fw.start()
    }

    /// 같은 기기의 FWPlayer 가 곡을 불러오거나 재생하는 중이면 무음 오디오를 쉬고, 멈추면 다시 켠다.
    func updateFilesBusy() {
        guard role == .player else { return }
        let busy = fw.isConnected && (fw.state.map { $0.isPlaying || $0.isLoading } ?? false)
        guard BackgroundKeepAlive.fileBusy != busy else { return }
        BackgroundKeepAlive.fileBusy = busy
        BackgroundKeepAlive.shared.apply(enabled: BackgroundKeepAlive.isEnabled(isRemote: false))
        AppLog.shared.add("백그라운드", busy ? "같은 기기의 FWPlayer 재생 감지 — 무음 오디오 유지를 잠시 끔" : "FWPlayer 재생 끝 — 무음 오디오 유지를 다시 켬")
    }
}
