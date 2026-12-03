import SwiftUI

// AppModel 의 리모컨 쪽 보조 기능을 분리한 확장:
// 연결 확인 · 낙관적 갱신 · 대기열/플레이리스트 추가 명령 · ack 처리 · 토스트 · 내 순서
extension AppModel {

    // MARK: - 리모컨 낙관적 갱신 (응답을 기다리지 않고 화면부터 바꾼다)

    /// 리모컨에서 연결이 없으면 화면을 바꾸지 않고 토스트로 알린 뒤 false. (플레이어 역할은 항상 true)
    func requireConnection() -> Bool {
        guard role == .remote, !multipeer.isConnected else { return true }
        showToast("⚠️ 아이패드와 연결되어 있지 않아 명령을 보내지 못했습니다")
        return false
    }

    /// 이 앱이 관리하는 대기열에서 현재 곡 다음 항목
    var nextQueueEntry: QueueEntry? {
        guard let np = nowPlaying, !appQueue.isEmpty else { return nil }
        let storeID = np.storeID.map { MusicLibraryProvider.storePrefix + $0 }
        guard let idx = appQueue.firstIndex(where: { $0.id == np.itemID || $0.id == storeID }),
              idx + 1 < appQueue.count else { return nil }
        return appQueue[idx + 1]
    }

    /// 재생/일시정지: 화면·진행바를 즉시 바꾸고 명령 전송. 플레이어의 실제 상태가 곧 와서 확정한다.
    func sendPlayPause() {
        guard requireConnection() else { return }
        if var np = nowPlaying {
            let elapsed = currentElapsed()
            np.isPlaying.toggle()
            nowPlaying = np
            optimisticPlaying = np.isPlaying
            optimisticPlayUntil = Date().addingTimeInterval(0.8)
            if var p = playback {
                p.elapsed = elapsed
                p.isPlaying = np.isPlaying
                playback = p
                playbackReceivedAt = Date()
            }
        }
        sendCommand(.playPause)
        scheduleResyncIfSilent()
    }

    /// 셔플 토글 (끔 ↔ 켬)
    func toggleRemoteShuffle() {
        guard requireConnection() else { return }
        if var np = nowPlaying {
            np.shuffleMode = (np.shuffleMode ?? 0) == 0 ? 1 : 0
            nowPlaying = np
        }
        sendCommand(.toggleShuffle)
        scheduleResyncIfSilent()
    }

    /// 반복 토글 (없음 → 전체 → 한 곡 → 없음). 코드: 0 없음, 1 한 곡, 2 전체
    func toggleRemoteRepeat() {
        guard requireConnection() else { return }
        if var np = nowPlaying {
            switch np.repeatMode ?? 0 {
            case 0: np.repeatMode = 2
            case 2: np.repeatMode = 1
            default: np.repeatMode = 0
            }
            nowPlaying = np
        }
        sendCommand(.toggleRepeat)
        scheduleResyncIfSilent()
    }

    /// 낙관적 갱신 뒤 플레이어 응답이 한동안 없으면(명령 유실 등) 실제 상태를 다시 받아 온다.
    func scheduleResyncIfSilent() {
        let sentAt = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self, self.multipeer.isConnected, self.lastNowPlayingAt < sentAt else { return }
            self.sendCommand(.syncNowPlaying)
        }
    }

    /// 리모컨: 곡 하나를 아이패드 재생 큐에 추가(다음 곡 / 맨 뒤). 결과 토스트는 플레이어의 ack 로 띄운다.
    func enqueue(itemID: String, title: String?, artist: String? = nil, next: Bool) {
        let req = EnqueueRequest(itemID: itemID, title: title, artist: artist)
        multipeer.send(Packet(command: CommandMessage(command: next ? .enqueueNext : .enqueueLater,
                                                      enqueue: req)))
    }

    /// 리모컨: 곡을 플레이리스트에 추가. 결과 토스트는 ack 로.
    func addToPlaylist(itemID: String, playlistID: String, songTitle: String?, playlistTitle: String?) {
        let req = AddToPlaylistRequest(itemID: itemID, playlistID: playlistID,
                                       songTitle: songTitle, playlistTitle: playlistTitle)
        multipeer.send(Packet(command: CommandMessage(command: .addToPlaylist, addToPlaylist: req)))
    }

    /// 플레이어의 명령 처리 결과 → 토스트(실패는 사유와 함께)
    func handleAck(_ ack: AckMessage) {
        let name = ack.title ?? ""
        guard ack.ok else {
            showToast("⚠️ 실패" + (ack.message.map { ": \($0)" } ?? ""))
            return
        }
        switch ack.command {
        case .enqueueNext:   showToast("다음에 재생: \(name)")
        case .enqueueLater:  showToast("맨 뒤에 추가: \(name)")
        case .addToPlaylist: showToast("플레이리스트에 추가: \(name)")
        default: break
        }
    }

    /// 플레이어: 앱이 관리하는 대기열을 리모컨에 전송
    func sendQueue() {
        guard role == .player else { return }
        appQueue = library.managedQueue   // 아이패드 화면의 '다음 곡' 미리보기용
        multipeer.send(Packet(queue: QueueMessage(entries: library.managedQueue)))
    }

    // MARK: - 내 순서 (플레이리스트/앨범 곡 순서)

    func orderKey(_ category: LibraryCategory, _ id: String) -> String { "\(category.rawValue):\(id)" }

    /// 저장된 내 순서를 적용한 목록(새로 생긴 곡은 뒤에, 사라진 곡은 무시)
    func ordered(_ items: [LibraryItem], key: String) -> [LibraryItem] {
        guard let order = customOrders[key], !order.isEmpty else { return items }
        var pos: [String: Int] = [:]
        for (i, id) in order.enumerated() where pos[id] == nil { pos[id] = i }
        return items.enumerated().sorted { a, b in
            let pa = pos[a.element.id] ?? Int.max
            let pb = pos[b.element.id] ?? Int.max
            return pa != pb ? pa < pb : a.offset < b.offset
        }.map { $0.element }
    }

    func setOrder(_ ids: [String], key: String) {
        customOrders[key] = ids
        persistOrders()
    }

    func resetOrder(key: String) {
        customOrders[key] = nil
        persistOrders()
    }

    func persistOrders() {
        if let d = try? JSONEncoder().encode(customOrders) { UserDefaults.standard.set(d, forKey: "customOrders") }
    }

    /// 짧은 확인 토스트 표시
    func showToast(_ text: String) {
        enqueueToast = text
        let token = UUID(); enqueueToastToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.enqueueToastToken == token else { return }
            self.enqueueToast = nil
        }
    }
}
