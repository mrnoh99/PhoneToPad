import SwiftUI

// 보관함 > 외장하드(파일): 아이패드의 FWPlayer 가 읽을 수 있는 음악 소스(SMB 공유·외장하드 폴더)를 PhoneToPad 의 보관함 모양으로 탐색하고 재생한다.
// 목록은 폴더 단위다 — FWPlayer 는 목록에 파일 이름·폴더·크기만 보내므로 앨범/아티스트 정보는 재생을 시작한 곡에 대해서만 나온다.

/// 보관함 안에서 외장하드 화면으로 이동하는 길
enum FilesRoute: Hashable {
    case root
    case folder(sourceID: String, path: String, title: String)
    case playlist(id: String, title: String)
}

struct FilesRouteView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var fw: FWPlayerClient
    let route: FilesRoute

    var body: some View {
        switch route {
        case .root:
            FilesRootScreen(app: app, fw: fw)
        case .folder(let sourceID, let path, let title):
            FilesFolderScreen(app: app, fw: fw, sourceID: sourceID, path: path, title: title)
        case .playlist(let id, let title):
            FilesPlaylistScreen(app: app, fw: fw, playlistID: id, title: title)
        }
    }
}

// MARK: - 첫 화면: 연결 상태 · 소스 · 플레이리스트

private struct FilesRootScreen: View {
    @ObservedObject var app: AppModel
    @ObservedObject var fw: FWPlayerClient
    @State private var showPIN = false
    @State private var pin = ""

    private var statusColor: Color {
        switch fw.status {
        case .connected: return .green
        case .failed: return .red
        case .idle: return .secondary
        default: return .orange
        }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Circle().fill(statusColor).frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fw.isConnected ? "FWPlayer 연결됨" : "FWPlayer")
                            .font(.callout.weight(.semibold))
                        Text(fw.status.text + (fw.playerName.map { fw.isConnected ? " — \($0)" : "" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    if fw.status == .awaitingPIN {
                        Button("PIN 입력") { pin = ""; showPIN = true }
                            .buttonStyle(.bordered)
                    } else if !fw.isConnected {
                        Button("다시 찾기") { fw.rescan() }
                            .buttonStyle(.bordered)
                    }
                }
                if let note = fw.protocolNote {
                    Text(note).font(.caption).foregroundStyle(.orange)
                }
                // 같은 와이파이에 FWPlayer 가 둘 이상 보이면(예: Mac) 고른다
                if fw.players.count > 1 {
                    ForEach(fw.players) { p in
                        Button { fw.connect(to: p) } label: {
                            Label(p.name, systemImage: "externaldrive.connected.to.line.below")
                        }
                    }
                }
            } footer: {
                if !fw.isConnected {
                    Text("아이패드에서 FWPlayer 를 켜 두세요. 처음 연결할 때는 FWPlayer 화면에 나온 PIN 을 입력합니다. 같은 와이파이여야 합니다.")
                }
            }

            if fw.isConnected {
                Section("음악 소스") {
                    if let sources = fw.library?.sources, !sources.isEmpty {
                        ForEach(sources) { s in
                            NavigationLink(value: FilesRoute.folder(sourceID: s.id, path: "", title: s.displayName)) {
                                LibraryRow(title: s.displayName, subtitle: nil, leading: .icon(s.symbolName))
                            }
                        }
                    } else if fw.library == nil {
                        HStack { ProgressView(); Text("소스를 불러오는 중…").foregroundStyle(.secondary) }
                    } else {
                        Text("FWPlayer 에 등록된 음악 소스가 없습니다. 아이패드의 FWPlayer 에서 SMB 공유나 폴더를 추가하세요.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let playlists = fw.library?.playlists, !playlists.isEmpty {
                    Section("FWPlayer 플레이리스트") {
                        ForEach(playlists) { p in
                            NavigationLink(value: FilesRoute.playlist(id: p.id, title: p.name)) {
                                LibraryRow(title: p.name, subtitle: "\(p.tracks.count)곡", leading: .icon("music.note.list"))
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .bottomClearance()
        .navigationTitle("외장하드")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { if fw.isConnected { fw.requestLibrary() } else { fw.rescan() } }
        .onAppear { if fw.isConnected { fw.requestLibrary() } }
        .onChange(of: fw.needsPINEntry) { _, needs in if needs { pin = ""; showPIN = true } }
        .alert("FWPlayer PIN", isPresented: $showPIN) {
            TextField("PIN", text: $pin).keyboardType(.numberPad)
            Button("연결") { fw.authenticate(with: pin.trimmingCharacters(in: .whitespaces)) }
            Button("취소", role: .cancel) {}
        } message: {
            Text(fw.authError ?? "아이패드의 FWPlayer 화면에 표시된 PIN 을 입력하세요.")
        }
    }
}

// MARK: - 폴더

private struct FilesFolderScreen: View {
    @ObservedObject var app: AppModel
    @ObservedObject var fw: FWPlayerClient
    let sourceID: String
    let path: String
    let title: String

    var body: some View {
        Group {
            if !fw.isConnected {
                LibraryPlaceholder(icon: "externaldrive", text: "FWPlayer 와 연결되면 폴더가 보입니다. (\(fw.status.text))")
            } else if let listing = fw.listing(sourceID: sourceID, path: path) {
                if let error = listing.error, !error.isEmpty {
                    LibraryPlaceholder(icon: "exclamationmark.triangle", text: error)
                } else if listing.items.isEmpty {
                    LibraryPlaceholder(icon: "folder", text: "비어 있는 폴더입니다.")
                } else {
                    list(listing)
                }
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("불러오는 중…").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(title.isEmpty ? "폴더" : title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { app.playFolderFiles(sourceID: sourceID, path: path) } label: {
                        Label("이 폴더 전체 재생", systemImage: "play.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(!fw.isConnected)
            }
        }
        // 요청이나 응답이 유실돼도 "불러오는 중…"에 멈추지 않게 몇 번 다시 요청한다
        .task(id: "\(fw.isConnected)|\(path)") {
            guard fw.isConnected else { return }
            for attempt in 0..<4 {
                if fw.listing(sourceID: sourceID, path: path) != nil { return }
                fw.browse(sourceID: sourceID, path: path)
                try? await Task.sleep(nanoseconds: UInt64(2 + attempt) * 1_000_000_000)
            }
        }
    }

    private func list(_ listing: FWRemoteListing) -> some View {
        let tracks = FWMapping.audioTracks(in: listing)
        return List {
            ForEach(listing.items) { item in
                switch item.kind {
                case .directory:
                    NavigationLink(value: FilesRoute.folder(sourceID: sourceID, path: item.path, title: item.name)) {
                        LibraryRow(title: item.name, subtitle: nil, leading: .icon("folder.fill"))
                    }
                case .audio:
                    FileTrackRow(app: app, fw: fw, sourceID: sourceID, item: item, folderTracks: tracks)
                }
            }
        }
        .listStyle(.plain)
        .bottomClearance()
        .refreshable { fw.browse(sourceID: sourceID, path: path) }
    }
}

// MARK: - PhoneToPad 곡 행과 같은 구성 (☆ · 앨범아트 자리 · 제목/부제 · 길이 · ⋯)

/// 곡 행 맨 앞의 별 — PhoneToPad 의 곡 목록과 같은 모양(좁은 20pt, 켜지면 노란색). FWPlayer 의 Favorites 에 넣고 뺀다.
struct FileStar: View {
    @ObservedObject var fw: FWPlayerClient
    let track: FWRemoteQueueTrack?

    var body: some View {
        let on = track.map { fw.isFavorite($0) } ?? false
        Button {
            guard let track else { return }
            Haptics.light()
            fw.toggleFavorite(track)
        } label: {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 11))
                .foregroundStyle(on ? Color.yellow : Color.white.opacity(0.28))
                .frame(width: 20, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(track == nil)
        .opacity(track == nil && !on ? 0.25 : 1)
        .accessibilityLabel(on ? "즐겨찾기 해제" : "즐겨찾기에 추가")
    }
}

/// 재생 화면 제목 줄의 별(파일 재생 중) — Apple Music 곡의 별 버튼과 같은 모양
struct FilesNowPlayingStar: View {
    @ObservedObject var fw: FWPlayerClient
    let track: FWRemoteQueueTrack

    var body: some View {
        let on = fw.isFavorite(track)
        Button {
            Haptics.light()
            fw.toggleFavorite(track)
        } label: {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(on ? Color.yellow : Color.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(0.18)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "즐겨찾기 해제" : "즐겨찾기에 추가")
    }
}

/// 파일 곡 한 행 — PhoneToPad 의 곡 행과 같은 구성: ☆ · 앨범아트 자리 · 제목/부제 · 길이 · ⋯ 메뉴.
/// 재생 중인 곡은 앨범아트 위에 스피커 배지, 이미 재생한 곡(dim)은 흐리게.
private struct FileSongRow<MenuItems: View>: View {
    let app: AppModel
    @ObservedObject var fw: FWPlayerClient
    let track: FWRemoteQueueTrack?
    let title: String
    var subtitle: String? = nil
    var duration: Double? = nil
    var art: Data? = nil
    var isCurrent = false
    var dim = false
    let onTap: () -> Void
    @ViewBuilder let menu: () -> MenuItems

    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""

    var body: some View {
        HStack(spacing: 0) {
            FileStar(fw: fw, track: track)
            Button {
                Haptics.light()
                onTap()
            } label: {
                LibraryRow(title: title, subtitle: subtitle, duration: duration,
                           leading: art.map { LibraryRow.Leading.art($0) } ?? .icon("music.note"),
                           highlight: isCurrent ? app.themeAccent : nil, playing: isCurrent)
                    .opacity(dim ? 0.6 : 1)
            }
            .buttonStyle(.plain)
            Menu {
                menu()
                if let track {
                    Divider()
                    addToPlaylistMenu(track)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("\(title) 메뉴")
            }
            .buttonStyle(.plain)
        }
        .alert("새 플레이리스트", isPresented: $showNewPlaylist) {
            TextField("이름", text: $newPlaylistName)
            Button("만들기") {
                if let track { app.createFilesPlaylist(name: newPlaylistName, tracks: [track]) }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("FWPlayer 에 새 플레이리스트를 만들고 이 곡을 넣습니다.")
        }
    }

    /// "플레이리스트에 추가 ▸" — FWPlayer 의 플레이리스트 목록(즐겨찾기 포함)과 "새 플레이리스트…"
    @ViewBuilder
    private func addToPlaylistMenu(_ track: FWRemoteQueueTrack) -> some View {
        Menu {
            Button {
                newPlaylistName = ""
                showNewPlaylist = true
            } label: {
                Label("새 플레이리스트…", systemImage: "plus")
            }
            let playlists = fw.library?.playlists ?? []
            if !playlists.isEmpty { Divider() }
            ForEach(playlists) { playlist in
                Button(playlist.name) { app.addFilesToPlaylist(playlist, tracks: [track]) }
            }
        } label: {
            Label("플레이리스트에 추가", systemImage: "music.note.list")
        }
        .disabled(!fw.isConnected)
    }
}

/// 폴더 안의 파일 한 곡 행
private struct FileTrackRow: View {
    let app: AppModel
    @ObservedObject var fw: FWPlayerClient
    let sourceID: String
    let item: FWRemoteFileItem
    let folderTracks: [FWRemoteQueueTrack]

    private var track: FWRemoteQueueTrack { FWMapping.queueTrack(sourceID: sourceID, item: item) }
    private var index: Int { folderTracks.firstIndex { $0.path == item.path } ?? 0 }
    private var isCurrent: Bool {
        guard let c = fw.currentTrack else { return false }
        return c.sourceID == sourceID && c.path == item.path
    }

    var body: some View {
        FileSongRow(app: app, fw: fw, track: track, title: track.title,
                    subtitle: item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
                    art: isCurrent ? fw.currentTrack.flatMap { fw.artworkByTrack[$0.id] } : nil,
                    isCurrent: isCurrent,
                    onTap: { app.playFiles(folderTracks, startAt: index) }) {   // 탭: 이 폴더에서 이 곡부터 재생
            Button { app.playFiles([track], startAt: 0) } label: { Label("지금 재생", systemImage: "play.fill") }
            Button { app.playFiles(folderTracks, startAt: index) } label: { Label("여기부터 재생", systemImage: "play.circle") }
            Button { app.queueFiles([track], next: true, label: track.title) } label: {
                Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { app.queueFiles([track], next: false, label: track.title) } label: {
                Label("대기열에 추가", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
        }
        // 다른 곡 목록과 같은 스와이프: 오른쪽으로 밀면 다음에 재생, 왼쪽으로 밀면 대기열에 추가
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { app.queueFiles([track], next: true, label: track.title) } label: {
                Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button { app.queueFiles([track], next: false, label: track.title) } label: {
                Label("대기열에 추가", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            .tint(.orange)
        }
    }
}

// MARK: - FWPlayer 플레이리스트

private struct FilesPlaylistScreen: View {
    @ObservedObject var app: AppModel
    @ObservedObject var fw: FWPlayerClient
    let playlistID: String
    let title: String

    private var playlist: FWRemotePlaylist? { fw.library?.playlists.first { $0.id == playlistID } }

    var body: some View {
        Group {
            if let playlist, !playlist.tracks.isEmpty {
                List {
                    ForEach(Array(playlist.tracks.enumerated()), id: \.offset) { i, t in
                        let isCurrent = fw.currentTrack.map { $0.sourceID == t.sourceID && $0.path == t.path } ?? false
                        FileSongRow(app: app, fw: fw, track: t, title: t.title,
                                    art: isCurrent ? fw.currentTrack.flatMap { fw.artworkByTrack[$0.id] } : nil,
                                    isCurrent: isCurrent,
                                    onTap: { app.playFiles(playlist.tracks, startAt: i, playlistID: playlistID) }) {
                            Button { app.playFiles([t], startAt: 0) } label: { Label("지금 재생", systemImage: "play.fill") }
                            Button { app.playFiles(playlist.tracks, startAt: i, playlistID: playlistID) } label: {
                                Label("여기부터 재생", systemImage: "play.circle")
                            }
                            Button { app.queueFiles([t], next: true, label: t.title) } label: {
                                Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward")
                            }
                            Button { app.queueFiles([t], next: false, label: t.title) } label: {
                                Label("대기열에 추가", systemImage: "text.line.last.and.arrowtriangle.forward")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .bottomClearance()
            } else {
                LibraryPlaceholder(icon: "music.note.list", text: "곡이 없거나 FWPlayer 와 연결되어 있지 않습니다.")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 파일 재생 대기열 (재생 화면의 대기열 버튼) — PhoneToPad 대기열 화면과 같은 구성

/// 끌고 있는 행(대기열 번호)과 세로 이동량
private struct FilesDragInfo: Equatable {
    var index: Int
    var y: CGFloat
}

private struct FilesRowHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 외장하드(파일) 재생 중의 대기열 — FWPlayer 의 대기열이다. Apple Music 대기열과 따로 있다.
/// PhoneToPad 의 대기열 화면과 같은 구성: 위에 반복/셔플/처음부터 재생, 이미 재생한 곡(현재 곡 위, 흐리게), 재생 대기열(현재 곡부터),
/// 행은 ☆ · 앨범아트 자리 · 제목/아티스트 · 길이 · ⋯ · ≡(끌어서 순서 변경). 편집은 곧바로 반영된다.
struct FilesQueueView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var fw: FWPlayerClient
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @GestureState private var drag: FilesDragInfo?
    @State private var rowHeight: CGFloat = 56

    private var queue: [FWRemoteTrack] { fw.state?.queue ?? [] }
    private var hasCurrent: Bool { fw.state?.currentIndex != nil && !queue.isEmpty }
    /// 현재 곡의 대기열 번호(현재 곡이 없으면 0)
    private var cur: Int { hasCurrent ? min(max(fw.state?.currentIndex ?? 0, 0), queue.count - 1) : 0 }
    private var shuffleOn: Bool { fw.state?.isShuffled ?? false }
    private var repeatMode: Int { fw.state?.repeatMode ?? 0 }   // FWPlayer: 0 끔 / 1 전체 / 2 한 곡
    private var repeatLabel: String {
        switch repeatMode { case 1: return "전체 반복"; case 2: return "한 곡 반복"; default: return "반복 안 함" }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controls
                if queue.isEmpty {
                    LibraryPlaceholder(icon: "music.note.list", text: "파일 재생 대기열이 비어 있습니다. 보관함의 외장하드에서 곡을 고르세요.")
                } else {
                    ScrollViewReader { proxy in
                        List {
                            if hasCurrent, cur > 0 {
                                Section {
                                    ForEach(0..<cur, id: \.self) { i in
                                        playedRow(queue[i], index: i).id("fq-\(i)")
                                    }
                                } header: {
                                    Text("재생한 곡 (\(cur)곡)")
                                }
                            }
                            Section {
                                ForEach(cur..<queue.count, id: \.self) { i in
                                    upcomingRow(queue[i], index: i).id("fq-\(i)")
                                }
                            } header: {
                                Text("재생 대기열 (\(queue.count - cur)곡)")
                            } footer: {
                                Text("외장하드(FWPlayer) 대기열입니다. Apple Music 대기열과 따로 있습니다. 오른쪽 ≡ 를 끌어 순서를 바꾸고, 왼쪽으로 밀어 지울 수 있으며 바로 반영됩니다.")
                            }
                        }
                        .listStyle(.plain)
                        .scrollDisabled(drag != nil)
                        .onPreferenceChange(FilesRowHeightKey.self) { if $0 > 0 { rowHeight = $0 } }
                        .onAppear {
                            guard hasCurrent, cur > 0 else { return }
                            DispatchQueue.main.async { proxy.scrollTo("fq-\(cur)", anchor: .top) }
                        }
                    }
                }
            }
            .navigationTitle("재생 대기열")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } }
                if !queue.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("모두 지우기", role: .destructive) { confirmClear = true }
                    }
                }
            }
            .confirmationDialog("파일 대기열 \(queue.count)곡을 모두 지울까요?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("모두 지우기", role: .destructive) { fw.clearQueue() }
                Button("취소", role: .cancel) {}
            }
        }
        .presentationDetents([.large])
    }

    // MARK: 위쪽 조작(PhoneToPad 대기열 화면과 같은 구성)

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                toggle(title: repeatLabel, icon: repeatMode == 2 ? "repeat.1" : "repeat", on: repeatMode != 0) {
                    Haptics.light(); fw.cycleRepeat()
                }
                toggle(title: "셔플", icon: "shuffle", on: shuffleOn) {
                    Haptics.light(); fw.toggleShuffle()
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)

            Button {
                Haptics.light()
                fw.playIndex(0)
            } label: {
                Label("처음부터 재생", systemImage: "play.fill")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(app.themeAccent.opacity(0.9), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .disabled(queue.isEmpty)
        }
    }

    private func toggle(title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title).font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background((on ? app.themeAccent.opacity(0.9) : Color.white.opacity(0.08)),
                        in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(on ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: 행

    private func artwork(for t: FWRemoteTrack, isCurrent: Bool) -> Data? {
        isCurrent ? fw.artworkByTrack[t.id] : nil
    }

    /// 이미 재생한 곡: 흐리게. 탭하면 그 곡을 다시 재생한다.
    private func playedRow(_ t: FWRemoteTrack, index: Int) -> some View {
        let qt = FWMapping.queueTrack(from: t)
        return FileSongRow(app: app, fw: fw, track: qt, title: t.title, subtitle: t.artistLine ?? t.album,
                           duration: t.duration, dim: true,
                           onTap: { fw.playIndex(index) }) {
            Button { fw.playIndex(index) } label: { Label("지금 재생", systemImage: "play.fill") }
            if let qt {
                Button { app.queueFiles([qt], next: true, label: t.title) } label: {
                    Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button { app.queueFiles([qt], next: false, label: t.title) } label: {
                    Label("대기열에 추가", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            }
        }
    }

    /// 현재 곡 + 남은 곡. 현재 곡은 앨범아트 위에 스피커 배지, ≡ 자리는 비워 ⋯ 위치를 맞춘다.
    private func upcomingRow(_ t: FWRemoteTrack, index: Int) -> some View {
        let isCurrent = hasCurrent && index == cur
        let qt = FWMapping.queueTrack(from: t)
        let isLast = index == queue.count - 1
        return HStack(spacing: 0) {
            FileSongRow(app: app, fw: fw, track: qt, title: t.title, subtitle: t.artistLine ?? t.album,
                        duration: t.duration, art: artwork(for: t, isCurrent: isCurrent), isCurrent: isCurrent,
                        onTap: { fw.playIndex(index) }) {
                Button { fw.playIndex(index) } label: { Label("지금 재생", systemImage: "play.fill") }
                if let qt {
                    Button { app.queueFiles([qt], next: true, label: t.title) } label: {
                        Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    Button { app.queueFiles([qt], next: false, label: t.title) } label: {
                        Label("대기열에 추가", systemImage: "text.line.last.and.arrowtriangle.forward")
                    }
                }
                if !isCurrent {
                    Divider()
                    Button { fw.moveQueue(from: [index], to: index - 1) } label: { Label("위로 이동", systemImage: "arrow.up") }
                        .disabled(index <= cur + 1)
                    Button { fw.moveQueue(from: [index], to: index + 2) } label: { Label("아래로 이동", systemImage: "arrow.down") }
                        .disabled(isLast)
                    Divider()
                    Button(role: .destructive) { fw.removeFromQueue(at: [index]) } label: {
                        Label("대기열에서 제거", systemImage: "trash")
                    }
                }
            }
            if !isCurrent {
                handle(index: index)
            } else {
                Color.clear.frame(width: 48, height: 48)
            }
        }
        .background(GeometryReader { g in Color.clear.preference(key: FilesRowHeightKey.self, value: g.size.height) })
        // 끄는 동안: 끌고 있는 행은 손가락을 따라가고, 놓을 자리에 선을 그린다
        .offset(y: drag.map { $0.index == index ? $0.y : 0 } ?? 0)
        .zIndex(drag?.index == index ? 1 : 0)
        .background(drag?.index == index ? Color.white.opacity(0.10) : Color.clear)
        .overlay(alignment: dropLineAtTop(index) ? .top : .bottom) {
            if let d = drag, d.index != index, target(from: d.index, translation: d.y) == index {
                Rectangle().fill(app.themeAccent).frame(height: 2)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: !isCurrent) {
            if !isCurrent {
                Button(role: .destructive) { fw.removeFromQueue(at: [index]) } label: { Label("제거", systemImage: "trash") }
            }
        }
    }

    /// 이동 손잡이(≡): 위아래로 끌어 순서를 바꾼다. 현재 곡 위(이미 들은 곡 쪽)로는 옮기지 않는다.
    private func handle(index: Int) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.body)
            .foregroundStyle(drag?.index == index ? app.themeAccent : Color.secondary)
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($drag) { v, state, _ in
                        state = FilesDragInfo(index: index, y: v.translation.height)
                    }
                    .onEnded { v in
                        let to = target(from: index, translation: v.translation.height)
                        guard to != index else { return }
                        // FWPlayer 의 moveQueue 는 '이 번호 앞으로' 이므로 아래로 갈 때는 한 칸 더한다
                        fw.moveQueue(from: [index], to: to > index ? to + 1 : to)
                        Haptics.selection()
                    }
            )
            .accessibilityLabel("순서 이동")
    }

    /// 끌어 옮긴 거리만큼 행을 건너 도착할 대기열 번호(현재 곡 다음 ~ 맨 끝)
    private func target(from: Int, translation: CGFloat) -> Int {
        let steps = Int((translation / max(rowHeight, 40)).rounded())
        return min(max(from + steps, cur + 1), queue.count - 1)
    }

    private func dropLineAtTop(_ index: Int) -> Bool {
        guard let d = drag else { return true }
        return index <= d.index
    }
}
