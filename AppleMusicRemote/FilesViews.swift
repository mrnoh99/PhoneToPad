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

/// 파일 한 곡 행 — 보관함의 곡 행과 같은 모양(앨범아트 자리 · 제목 · ⋯ 메뉴, 스와이프)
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
        HStack(spacing: 0) {
            Button {
                Haptics.light()
                app.playFiles(folderTracks, startAt: index)   // 탭: 이 폴더에서 이 곡부터 재생
            } label: {
                LibraryRow(title: track.title,
                           subtitle: item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
                           leading: .icon(isCurrent ? "speaker.wave.2.fill" : "music.note"),
                           highlight: isCurrent ? app.themeAccent : nil)
            }
            .buttonStyle(.plain)
            Menu {
                Button { app.playFiles([track], startAt: 0) } label: { Label("지금 재생", systemImage: "play.fill") }
                Button { app.playFiles(folderTracks, startAt: index) } label: { Label("여기부터 재생", systemImage: "play.circle") }
                Button { app.queueFiles([track], next: true, label: track.title) } label: {
                    Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button { app.queueFiles([track], next: false, label: track.title) } label: {
                    Label("대기열에 추가", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("\(track.title) 메뉴")
            }
            .buttonStyle(.plain)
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
                        Button {
                            Haptics.light()
                            app.playFiles(playlist.tracks, startAt: i, playlistID: playlistID)
                        } label: {
                            LibraryRow(title: t.title, subtitle: nil, leading: .icon("music.note"))
                        }
                        .buttonStyle(.plain)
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

// MARK: - 파일 재생 대기열 (재생 화면의 대기열 버튼)

/// 외장하드(파일) 재생 중의 대기열 — FWPlayer 의 대기열이다. Apple Music 대기열과 따로 있다.
/// 한 줄 목록에 현재 위치가 있고(들은 곡은 위에 남는다), 편집은 바로 반영된다.
struct FilesQueueView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var fw: FWPlayerClient
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    private var queue: [FWRemoteTrack] { fw.state?.queue ?? [] }
    private var currentIndex: Int? { fw.state?.currentIndex }

    var body: some View {
        NavigationStack {
            Group {
                if queue.isEmpty {
                    LibraryPlaceholder(icon: "music.note.list", text: "파일 재생 대기열이 비어 있습니다. 보관함의 외장하드에서 곡을 고르세요.")
                } else {
                    ScrollViewReader { proxy in
                        List {
                            Section {
                                ForEach(Array(queue.enumerated()), id: \.offset) { i, t in
                                    row(t, index: i).id(i)
                                }
                                .onDelete { offsets in fw.removeFromQueue(at: offsets.sorted()) }
                                .onMove { from, to in fw.moveQueue(from: from.sorted(), to: to) }
                            } header: {
                                Text("재생 대기열 (\(queue.count)곡)")
                            } footer: {
                                Text("외장하드(FWPlayer) 대기열입니다. Apple Music 대기열과 따로 있습니다. 왼쪽으로 밀어 지울 수 있고, 바로 반영됩니다.")
                            }
                        }
                        .listStyle(.plain)
                        .onAppear {
                            if let c = currentIndex { DispatchQueue.main.async { proxy.scrollTo(c, anchor: .center) } }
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

    private func row(_ t: FWRemoteTrack, index: Int) -> some View {
        let isCurrent = index == currentIndex
        return Button {
            Haptics.light()
            fw.playIndex(index)
        } label: {
            LibraryRow(title: t.title, subtitle: t.artistLine ?? t.album,
                       duration: t.duration,
                       leading: .icon(isCurrent ? "speaker.wave.2.fill" : "music.note"),
                       highlight: isCurrent ? app.themeAccent : nil)
        }
        .buttonStyle(.plain)
    }
}
