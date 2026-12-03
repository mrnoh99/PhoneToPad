import SwiftUI
import UIKit
import SACD30nKit

/// 리모컨 최상위: Apple Music 과 동일한 하단 탭 [홈 · 새로운 음악 · 보관함 · 검색 · 리모콘].
/// 재생 화면은 Apple Music 처럼 미니플레이어를 탭해 전체화면으로 펼친다.
struct RemoteRootView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService

    var body: some View {
        TabView(selection: $app.remoteTab) {
            AppleMusicHomeView(app: app, net: net, mode: .home)
                .tag(RemoteTab.home)
                .tabItem { Label("홈", systemImage: "house.fill") }

            AppleMusicHomeView(app: app, net: net, mode: .new)
                .tag(RemoteTab.new)
                .tabItem { Label("새로운 음악", systemImage: "square.grid.2x2.fill") }

            MusicLibraryView(app: app, net: net)
                .tag(RemoteTab.library)
                .tabItem { Label("보관함", systemImage: "square.stack.fill") }

            AppleMusicHomeView(app: app, net: net, mode: .search)
                .tag(RemoteTab.search)
                .tabItem { Label("검색", systemImage: "magnifyingglass") }

            // Marantz SACD 30n 리모컨 (github.com/mrnoh99/SACD30N, SACD30nKit)
            SACD30nRemoteView(wideInsets: EdgeInsets(top: 56, leading: 0, bottom: 64, trailing: 0))
                .tag(RemoteTab.sacd)
                .tabItem { Label("리모콘", systemImage: "av.remote") }
        }
        // 미니플레이어 (탭 바 바로 위) — safeAreaInset 이라 리스트가 그만큼 공간을 비워 가리지 않음
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerBar(app: app, net: net)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
        }
        .sheet(isPresented: $app.showNowPlaying) {
            RemoteControlView(app: app, net: net)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
        .overlay(alignment: .bottom) {
            if let toast = app.enqueueToast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 130)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.enqueueToast)
    }
}

/// Apple Music 스타일 미니플레이어 — 앨범아트 + 제목 + 재생/다음. 탭하면 전체 재생 화면.
struct MiniPlayerBar: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    @State private var art: UIImage?

    private var hasTrack: Bool {
        guard let np = app.nowPlaying else { return false }
        return !np.title.isEmpty && np.title != "재생 중인 곡 없음"
    }
    private var isPlaying: Bool { app.nowPlaying?.isPlaying ?? false }

    var body: some View {
        if hasTrack, let np = app.nowPlaying {
            HStack(spacing: 10) {
                Group {
                    if let art { Image(uiImage: art).resizable().scaledToFill() }
                    else { Color.white.opacity(0.08).overlay(Image(systemName: "music.note").font(.system(size: 14)).foregroundStyle(.secondary)) }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6))

                Text(np.title).font(.callout).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 0)

                Button { app.sendCommand(.playPause) } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
                .buttonStyle(.plain).foregroundStyle(.white)
                Button { app.sendCommand(.next) } label: {
                    Image(systemName: "forward.fill").font(.title3)
                }
                .buttonStyle(.plain).foregroundStyle(.white)
                .padding(.leading, 6)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture { app.showNowPlaying = true }
            .task(id: np.artworkJPEG) {
                let d = np.artworkJPEG
                art = await Task.detached(priority: .userInitiated) { d.flatMap { UIImage(data: $0) } }.value
            }
        }
    }
}

/// 라이브러리 탭: 아이패드(플레이어)의 음악 목록을 받아와 보여주고, 탭하면 아이패드에서 재생한다.
/// - 플레이리스트: Apple Music 의 폴더(트리) 구조 그대로
/// - 앨범: 지금 재생 중인 곡이 속한 앨범의 수록곡(목차)
struct MusicLibraryView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService

    @State private var category: LibraryCategory = .playlists
    @State private var searchText = ""
    @State private var path = NavigationPath()
    /// '현재 재생 중인 플레이리스트' 응답을 기다리는 중
    @State private var waitingCurrentPlaylist = false
    @State private var currentPlaylistError: String?

    private let currentPlaylistRequest = LibraryRequest(category: .playlists, current: true)

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("분류", selection: $category) {
                    ForEach(LibraryCategory.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, category == .playlists ? 4 : 8)

                if category == .playlists {
                    currentPlaylistButton
                }

                switch category {
                case .playlists:
                    PlaylistTreeList(app: app, net: net, parentID: nil, searchText: searchText)
                case .albums:
                    CurrentAlbumView(app: app, net: net, searchText: searchText)
                }
            }
            .navigationTitle("라이브러리")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: category == .playlists ? "플레이리스트 검색" : "곡 검색")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(!net.isConnected)
                }
            }
            .navigationDestination(for: PlaylistFolderRef.self) { ref in
                PlaylistFolderScreen(app: app, net: net, ref: ref)
            }
            .navigationDestination(for: LibraryCollectionRef.self) { ref in
                LibraryCollectionView(app: app, net: net, ref: ref)
            }
        }
        .onChange(of: category) { _, _ in searchText = "" }
        // 곡 메뉴 "앨범으로 이동" → 해당 앨범 상세로 이동
        .onChange(of: app.pendingAlbumNav) { _, ref in
            guard let ref else { return }
            path.append(ref)
            app.pendingAlbumNav = nil
        }
        // '현재 재생 중인 플레이리스트' 응답이 오면 그 플레이리스트 화면으로 이동
        .onChange(of: app.libraryLists[currentPlaylistRequest]) { _, list in
            guard waitingCurrentPlaylist, let list else { return }
            waitingCurrentPlaylist = false
            if let cid = list.collectionID, list.error == nil {
                openPlaylist(LibraryCollectionRef(category: .playlists, id: cid,
                                                  title: list.collectionTitle ?? "플레이리스트",
                                                  subtitle: list.collectionSubtitle))
            } else if let last = app.lastOpenedPlaylist {
                // 지금 재생 중인 플레이리스트가 없으면(예: 앨범으로 넘어가 듣는 중) 가장 최근에 연 플레이리스트로
                openPlaylist(last)
            } else {
                currentPlaylistError = list.error ?? "재생 중인 플레이리스트를 찾지 못했습니다."
            }
        }
        // 응답 없이 요청이 끝나면(타임아웃) 대기 표시 해제
        .onChange(of: app.libraryLoading.contains(currentPlaylistRequest)) { _, loading in
            if !loading, app.libraryLists[currentPlaylistRequest] == nil { waitingCurrentPlaylist = false }
        }
        .alert("현재 플레이리스트", isPresented: Binding(
            get: { currentPlaylistError != nil },
            set: { if !$0 { currentPlaylistError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(currentPlaylistError ?? "")
        }
    }

    /// 지금 재생 중인 플레이리스트를 다시 여는 버튼
    private var currentPlaylistButton: some View {
        Button {
            waitingCurrentPlaylist = true
            app.requestCurrent(.playlists)
        } label: {
            HStack(spacing: 8) {
                if waitingCurrentPlaylist {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "waveform")
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("현재 재생 중인 플레이리스트")
                        .font(.callout.weight(.semibold))
                    if let last = app.lastOpenedPlaylist {
                        Text("없으면 최근: \(last.title)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .foregroundStyle(app.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(!net.isConnected || waitingCurrentPlaylist)
        .opacity(net.isConnected ? 1 : 0.4)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func openPlaylist(_ ref: LibraryCollectionRef) {
        var newPath = NavigationPath()
        newPath.append(ref)
        path = newPath
    }

    private func refresh() {
        switch category {
        case .playlists:
            app.requestLibrary(.playlistTree, force: true)
        case .albums:
            app.requestCurrent(.albums)
        }
    }
}

extension LibraryRequest {
    /// 전체 플레이리스트(폴더 포함) 목록 요청
    static let playlistTree = LibraryRequest(category: .playlists)
}

// MARK: - 플레이리스트 트리

/// 플레이리스트 폴더로 들어가기 위한 값
struct PlaylistFolderRef: Hashable {
    var id: String
    var title: String
}

/// 플레이리스트 상세(수록곡)로 이동하기 위한 값
struct LibraryCollectionRef: Hashable, Codable {
    var category: LibraryCategory
    var id: String
    var title: String
    var subtitle: String?
}

/// 폴더 안 화면 (자체 검색 포함)
private struct PlaylistFolderScreen: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let ref: PlaylistFolderRef
    @State private var searchText = ""

    var body: some View {
        PlaylistTreeList(app: app, net: net, parentID: ref.id, searchText: searchText)
            .navigationTitle(ref.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "플레이리스트 검색")
    }
}

/// 한 단계(parentID 바로 아래)의 폴더·플레이리스트 목록. 검색 중이면 하위 전체에서 플레이리스트를 찾는다.
private struct PlaylistTreeList: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let parentID: String?
    let searchText: String

    var body: some View {
        LibraryLoadState(app: app, net: net, request: .playlistTree) { list in
            let visible = rows(in: list.items)
            if visible.isEmpty {
                LibraryPlaceholder(icon: "music.note.list",
                                   text: searchText.isEmpty ? "플레이리스트가 없습니다." : "검색 결과가 없습니다.")
            } else {
                List(visible) { item in
                    if item.isFolder == true {
                        NavigationLink(value: PlaylistFolderRef(id: item.id, title: item.title)) {
                            LibraryRow(title: item.title,
                                       subtitle: "\(childCount(of: item.id, in: list.items))개 항목",
                                       leading: .thumb(id: item.id, store: app.thumbs, placeholder: "folder"))
                        }
                    } else {
                        NavigationLink(value: LibraryCollectionRef(category: .playlists, id: item.id,
                                                                   title: item.title, subtitle: item.subtitle)) {
                            LibraryRow(title: item.title, subtitle: item.subtitle,
                                       leading: .thumb(id: item.id, store: app.thumbs, placeholder: "music.note.list"))
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    /// 상위 폴더가 목록에 없으면 최상위로 취급한다.
    private func parent(of item: LibraryItem, ids: Set<String>) -> String? {
        guard let p = item.parentID, ids.contains(p) else { return nil }
        return p
    }

    private func rows(in items: [LibraryItem]) -> [LibraryItem] {
        let ids = Set(items.map(\.id))
        let q = searchText.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            // 이 폴더의 모든 하위(자손)에서 이름으로 검색
            let scope = descendants(of: parentID, in: items, ids: ids)
            return scope.filter { $0.isFolder != true && $0.title.localizedCaseInsensitiveContains(q) }
        }
        let children = items.filter { parent(of: $0, ids: ids) == parentID }
        // Apple Music 처럼 폴더를 위에, 나머지는 원래 순서
        return children.filter { $0.isFolder == true } + children.filter { $0.isFolder != true }
    }

    private func descendants(of root: String?, in items: [LibraryItem], ids: Set<String>) -> [LibraryItem] {
        guard let root else { return items }
        var result: [LibraryItem] = []
        var frontier: Set<String> = [root]
        var visited: Set<String> = [root]
        while !frontier.isEmpty {
            let level = items.filter { item in
                guard let p = parent(of: item, ids: ids) else { return false }
                return frontier.contains(p) && !visited.contains(item.id)
            }
            result += level
            frontier = Set(level.map(\.id))
            visited.formUnion(frontier)
        }
        return result
    }

    private func childCount(of id: String, in items: [LibraryItem]) -> Int {
        items.filter { $0.parentID == id }.count
    }
}

/// 플레이리스트 상세: 수록곡 목록 + 재생/셔플 버튼.
struct LibraryCollectionView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let ref: LibraryCollectionRef

    @State private var searchText = ""
    @State private var showQueue = false

    private var request: LibraryRequest { LibraryRequest(category: ref.category, collectionID: ref.id) }
    private var hasItems: Bool { !(app.libraryLists[request]?.items.isEmpty ?? true) }

    var body: some View {
        VStack(spacing: 0) {
            CollectionHeader(app: app, title: ref.title, subtitle: ref.subtitle,
                             enabled: net.isConnected && hasItems, onTapArt: nil) { shuffle in
                app.playLibrary(PlayLibraryRequest(category: ref.category, collectionID: ref.id, shuffle: shuffle))
            }
            LibraryLoadState(app: app, net: net, request: request) { list in
                TrackList(app: app, items: list.items, searchText: searchText, showNumbers: false,
                          totalCount: list.totalCount) { item in
                    app.playLibrary(PlayLibraryRequest(category: ref.category, collectionID: ref.id,
                                                       itemID: item.id))
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showQueue = true } label: { Image(systemName: "list.bullet") }
                    .disabled(!net.isConnected || !hasItems)
            }
        }
        .sheet(isPresented: $showQueue) {
            QueueView(app: app, title: ref.title,
                      items: app.libraryLists[request]?.items ?? []) { item, shuffle in
                app.playLibrary(PlayLibraryRequest(category: ref.category, collectionID: ref.id,
                                                   itemID: item?.id, shuffle: shuffle))
            }
        }
        .onAppear {
            if ref.category == .playlists { app.lastOpenedPlaylist = ref }
        }
        .searchable(text: $searchText, prompt: "곡 검색")
    }
}

/// 재생 대기열 화면 (#5): 이 컬렉션의 수록곡을 큐처럼 보여주고 반복/셔플을 Apple Music 처럼 조작.
/// iOS 공개 API 로는 시스템 재생 큐를 읽을 수 없어, "재생될 곡 목록" 을 큐로 보여준다.
private struct QueueView: View {
    @ObservedObject var app: AppModel
    let title: String
    let items: [LibraryItem]
    /// (곡 or nil=처음부터, 셔플) → 재생
    let onPlay: (LibraryItem?, Bool?) -> Void
    @Environment(\.dismiss) private var dismiss

    private var shuffleOn: Bool { (app.nowPlaying?.shuffleMode ?? 0) != 0 }
    private var repeatMode: Int { app.nowPlaying?.repeatMode ?? 0 }
    private var repeatLabel: String {
        switch repeatMode { case 1: return "한 곡 반복"; case 2: return "전체 반복"; default: return "반복 안 함" }
    }
    private var repeatIcon: String { repeatMode == 1 ? "repeat.1" : "repeat" }

    /// 이 앱이 관리하는 대기열에서 '지금 곡부터' 남은 항목. 현재 곡을 못 찾으면 전체.
    private var managedRows: [QueueEntry] {
        let entries = app.appQueue
        guard !entries.isEmpty else { return [] }
        let np = app.nowPlaying
        let storeID = np?.storeID.map { MusicLibraryProvider.storePrefix + $0 }
        if let idx = entries.firstIndex(where: { $0.id == np?.itemID || $0.id == storeID }) {
            return Array(entries[idx...])
        }
        return entries
    }
    private func isCurrent(_ e: QueueEntry) -> Bool {
        guard let np = app.nowPlaying else { return false }
        return e.id == np.itemID || e.id == np.storeID.map { MusicLibraryProvider.storePrefix + $0 }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 반복 / 셔플 토글 (현재 재생에 바로 적용)
                HStack(spacing: 12) {
                    toggle(title: repeatLabel, icon: repeatIcon, on: repeatMode != 0) {
                        app.sendCommand(.toggleRepeat)
                    }
                    toggle(title: "셔플", icon: "shuffle", on: shuffleOn) {
                        app.sendCommand(.toggleShuffle)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)

                Button {
                    onPlay(nil, shuffleOn)
                    dismiss()
                } label: {
                    Label(shuffleOn ? "셔플 재생" : "처음부터 재생",
                          systemImage: shuffleOn ? "shuffle" : "play.fill")
                        .font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(app.themeAccent.opacity(0.9), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .disabled(items.isEmpty)

                if !managedRows.isEmpty {
                    List {
                        Section {
                            ForEach(managedRows) { e in
                                LibraryRow(title: e.title, subtitle: e.artist,
                                           leading: isCurrent(e) ? .playing : .icon("music.note"),
                                           highlight: isCurrent(e) ? app.themeAccent : nil)
                            }
                        } header: {
                            Text("재생 대기열 (\(managedRows.count)곡)")
                        } footer: {
                            Text("이 앱에서 시작한 재생과 '다음에 재생'으로 추가한 곡을 보여줍니다. Music 앱에서 직접 바꾼 대기열은 반영되지 않습니다.")
                        }
                    }
                    .listStyle(.plain)
                } else if items.isEmpty {
                    LibraryPlaceholder(icon: "music.note.list", text: "대기열이 비어 있습니다.")
                } else {
                    List {
                        Section("다음 재생 (\(items.count)곡)") {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 0) {
                                    Button {
                                        onPlay(item, shuffleOn)
                                        dismiss()
                                    } label: {
                                        LibraryRow(title: item.title, subtitle: item.subtitle,
                                                   duration: item.duration,
                                                   leading: .number(item.number ?? index + 1))
                                    }
                                    .buttonStyle(.plain)
                                    TrackMenu(app: app, item: item)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } }
            }
            .onAppear { app.sendCommand(.requestQueue) }
        }
        .presentationDetents([.large])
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
}

// MARK: - 현재 앨범

/// 지금 재생 중인 곡의 앨범 목차. 플레이어가 라이브러리 → 카탈로그 순으로 찾아서 보내준다.
/// 곡이 다른 앨범으로 바뀌면 자동으로 다시 받아온다.
private struct CurrentAlbumView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let searchText: String
    @State private var showArt = false
    @State private var showFull = false
    @State private var loadingFull = false
    @State private var fullAlbum: CatalogArtworkFetcher.AlbumResult?

    private let request = LibraryRequest(category: .albums, current: true)

    private var hasTrack: Bool {
        guard let np = app.nowPlaying else { return false }
        return !np.title.isEmpty && np.title != "재생 중인 곡 없음"
    }

    var body: some View {
        Group {
            if !net.isConnected && app.libraryLists[request] == nil {
                LibraryPlaceholder(icon: "ipad", text: "아이패드(플레이어) 연결을 기다리는 중")
            } else if !hasTrack {
                LibraryPlaceholder(icon: "square.stack", text: "재생 중인 곡이 없습니다.")
            } else {
                let list = app.libraryLists[request]
                let np = app.nowPlaying
                let collectionID = list?.collectionID
                VStack(spacing: 0) {
                    CollectionHeader(app: app,
                                     title: list?.collectionTitle ?? np?.album ?? "",
                                     subtitle: list?.collectionSubtitle ?? np?.albumArtist ?? np?.artist,
                                     enabled: net.isConnected && collectionID != nil && !(list?.items.isEmpty ?? true),
                                     showsArt: true,
                                     artJPEG: np?.artworkJPEG,
                                     onTapArt: { showArt = true }) { shuffle in
                        guard let collectionID else { return }
                        app.playLibrary(PlayLibraryRequest(category: .albums, collectionID: collectionID, shuffle: shuffle),
                                        showNowPlaying: false)
                    }
                    // 전체 앨범 보기 ↔ 라이브러리 목록 — 그 자리의 리스트를 교체
                    Button { toggleFullAlbum(np: np) } label: {
                        HStack(spacing: 8) {
                            if loadingFull {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: showFull ? "checklist" : "square.stack.3d.up.fill").font(.caption)
                            }
                            Text(showFull ? "라이브러리 목록 보기" : "전체 앨범 보기").font(.callout.weight(.semibold))
                            Spacer(minLength: 0)
                            Image(systemName: showFull ? "chevron.up" : "chevron.right").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(app.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)

                    if showFull {
                        FullAlbumInlineList(tracks: fullAlbum?.tracks, loading: loadingFull,
                                            currentTitle: np?.title ?? "", accent: app.accent,
                                            canPlay: net.isConnected && fullAlbum?.albumStoreID != nil,
                                            onPlay: playFullAlbumTrack)
                    } else {
                        LibraryLoadState(app: app, net: net, request: request) { list in
                            TrackList(app: app, items: list.items, searchText: searchText, showNumbers: true,
                                      totalCount: list.totalCount) { item in
                                guard let cid = list.collectionID else { return }
                                // 목차를 보면서 곡을 고르는 화면이라 탭을 바꾸지 않고 현재 곡 표시만 갱신
                                app.playLibrary(PlayLibraryRequest(category: .albums, collectionID: cid, itemID: item.id),
                                                showNowPlaying: false)
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showArt) {
            let list = app.libraryLists[request]
            AlbumArtSheet(title: list?.collectionTitle ?? app.nowPlaying?.album ?? "",
                          subtitle: list?.collectionSubtitle ?? app.nowPlaying?.albumArtist ?? app.nowPlaying?.artist,
                          artworkURL: list?.collectionArtworkURL.flatMap(URL.init(string:)),
                          fallbackJPEG: app.nowPlaying?.artworkJPEG)
        }
        .onAppear { refreshIfAlbumChanged() }
        .onChange(of: app.currentAlbumKey) { _, _ in
            fullAlbum = nil
            showFull = false
            refreshIfAlbumChanged()
        }
        .onChange(of: net.isConnected) { _, connected in
            if connected { app.fetchedAlbumKey = nil; refreshIfAlbumChanged() }
        }
    }

    /// 앨범이 바뀌었을 때만 새로 요청 (같은 앨범 안에서 곡이 바뀌면 강조 표시만 갱신)
    private func refreshIfAlbumChanged() {
        guard net.isConnected, hasTrack, let key = app.currentAlbumKey,
              app.fetchedAlbumKey != key else { return }
        app.fetchedAlbumKey = key
        app.requestCurrent(.albums)
    }

    /// 전체 앨범 ↔ 라이브러리 목록 전환. 처음 켤 때 카탈로그에서 전체 수록곡을 받아온다.
    private func toggleFullAlbum(np: NowPlayingMessage?) {
        if showFull {
            withAnimation(.easeInOut(duration: 0.2)) { showFull = false }
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) { showFull = true }
        guard fullAlbum == nil, let np else { return }
        loadingFull = true
        let album = app.libraryLists[request]?.collectionTitle ?? np.album
        let artist = np.albumArtist ?? np.artist
        CatalogArtworkFetcher.shared.albumTracks(title: np.title, artist: artist, album: album) { result in
            fullAlbum = result
            loadingFull = false
        }
    }

    /// 전체 앨범 리스트에서 곡 탭 → 앨범 전곡을 store 큐로 넣고 고른 곡부터 재생(앨범 화면 유지).
    private func playFullAlbumTrack(_ track: CatalogArtworkFetcher.AlbumTrack) {
        guard net.isConnected, let trackID = track.storeID else { return }
        let storeIDs = (fullAlbum?.tracks ?? []).compactMap { $0.storeID }
        guard !storeIDs.isEmpty else { return }
        app.playLibrary(PlayLibraryRequest(category: .albums,
                                           itemID: "store:\(trackID)",
                                           storeIDs: storeIDs),
                        showNowPlaying: false)
    }
}

// MARK: - 공용 구성 요소

/// 요청한 목록의 상태(연결 대기 / 로딩 / 에러 / 완료)를 처리하고, 완료되면 content 를 그린다.
/// 화면이 보일 때와 (재)연결될 때 자동으로 요청한다.
private struct LibraryLoadState<Content: View>: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let request: LibraryRequest
    @ViewBuilder let content: (LibraryListMessage) -> Content

    var body: some View {
        Group {
            if let list = app.libraryLists[request] {
                VStack(spacing: 0) {
                    if list.playerBuild != AppInfo.build {
                        BuildMismatchBanner(playerBuild: list.playerBuild)
                    }
                    if let err = list.error {
                        LibraryPlaceholder(icon: "exclamationmark.triangle", text: err, detail: list.detail) {
                            app.requestLibrary(request, force: true)
                        }
                    } else if list.items.isEmpty, request.current == true || list.playerBuild == nil {
                        LibraryPlaceholder(icon: "music.note", text: "목록이 비어 있습니다.", detail: list.detail) {
                            app.requestLibrary(request, force: true)
                        }
                    } else {
                        content(list)
                    }
                }
            } else if !net.isConnected {
                LibraryPlaceholder(icon: "ipad", text: "아이패드(플레이어) 연결을 기다리는 중")
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("목록을 받아오는 중…").font(.subheadline).foregroundStyle(.secondary)
                    if !app.libraryLoading.contains(request) {
                        Button("다시 시도") { app.requestLibrary(request, force: true) }
                            .font(.footnote)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { app.requestLibrary(request) }
        .onChange(of: request) { _, newValue in app.requestLibrary(newValue) }
        .onChange(of: net.isConnected) { _, connected in
            if connected { app.requestLibrary(request) }
        }
    }
}

/// 곡 목록. 현재 재생 중인 곡은 포인트 컬러 + 스피커 아이콘으로 표시한다.
private struct TrackList: View {
    @ObservedObject var app: AppModel
    let items: [LibraryItem]
    let searchText: String
    let showNumbers: Bool
    let totalCount: Int
    let onSelect: (LibraryItem) -> Void

    private var filtered: [LibraryItem] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || ($0.subtitle?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    /// 현재 곡: 라이브러리 ID → 카탈로그 ID → 제목 순으로 찾는다.
    private var currentID: String? {
        guard let np = app.nowPlaying else { return nil }
        if let id = np.itemID, items.contains(where: { $0.id == id }) { return id }
        if let sid = np.storeID {
            let id = MusicLibraryProvider.storePrefix + sid
            if items.contains(where: { $0.id == id }) { return id }
        }
        return items.first { $0.title == np.title }?.id
    }

    private func leading(for item: LibraryItem, index: Int, current: Bool) -> LibraryRow.Leading {
        if showNumbers { return current ? .playing : .number(item.number ?? index + 1) }
        if current { return .icon("speaker.wave.2.fill") }
        return .thumb(id: item.id, store: app.thumbs, placeholder: "music.note")   // 지연 로딩 썸네일
    }

    var body: some View {
        if items.isEmpty {
            LibraryPlaceholder(icon: "music.note", text: "곡이 없습니다.")
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                        let current = item.id == currentID
                        HStack(spacing: 0) {
                            Button { onSelect(item) } label: {
                                LibraryRow(title: item.title, subtitle: item.subtitle, duration: item.duration,
                                           leading: leading(for: item, index: index, current: current),
                                           highlight: current ? app.accent : nil)
                            }
                            .buttonStyle(.plain)
                            TrackMenu(app: app, item: item)
                        }
                        .id(item.id)
                    }
                    if totalCount > items.count {
                        Text("전체 \(totalCount)곡 중 \(items.count)곡만 표시합니다.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .listStyle(.plain)
                // 현재 곡이 보이도록 스크롤
                .onAppear {
                    if let id = currentID { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }
}

/// 곡 행 오른쪽의 ⋯ 메뉴 (Apple Music 처럼): 재생 큐에 추가 / 플레이리스트에 추가 / 앨범으로 이동
private struct TrackMenu: View {
    @ObservedObject var app: AppModel
    let item: LibraryItem
    @State private var showPlaylistPicker = false

    var body: some View {
        Menu {
            Button {
                app.enqueue(itemID: item.id, title: item.title, next: true)
            } label: { Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button {
                app.enqueue(itemID: item.id, title: item.title, next: false)
            } label: { Label("맨 뒤에 재생", systemImage: "text.line.last.and.arrowtriangle.forward") }

            Divider()
            Button {
                app.requestLibrary(.playlistTree)   // 목록이 없으면 받아 둔다
                showPlaylistPicker = true
            } label: { Label("플레이리스트에 추가", systemImage: "text.badge.plus") }

            if let albumID = item.albumID {
                Button {
                    app.pendingAlbumNav = LibraryCollectionRef(
                        category: .albums, id: albumID,
                        title: item.albumTitle ?? "앨범", subtitle: item.subtitle)
                } label: { Label("앨범으로 이동", systemImage: "square.stack") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showPlaylistPicker) {
            PlaylistPickerSheet(app: app, song: item)
        }
    }
}

/// "플레이리스트에 추가" 대상 선택 시트 — 사용자 플레이리스트 목록(폴더 제외).
private struct PlaylistPickerSheet: View {
    @ObservedObject var app: AppModel
    let song: LibraryItem
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var playlists: [LibraryItem] {
        let items = app.libraryLists[.playlistTree]?.items ?? []
        let nonFolder = items.filter { $0.isFolder != true }
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nonFolder }
        return nonFolder.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if app.libraryLists[.playlistTree] == nil {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("플레이리스트 목록을 받아오는 중…")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if playlists.isEmpty {
                    LibraryPlaceholder(icon: "music.note.list",
                                       text: searchText.isEmpty ? "플레이리스트가 없습니다." : "검색 결과가 없습니다.")
                } else {
                    List(playlists) { pl in
                        Button {
                            app.addToPlaylist(itemID: song.id, playlistID: pl.id,
                                              songTitle: song.title, playlistTitle: pl.title)
                            dismiss()
                        } label: {
                            LibraryRow(title: pl.title, subtitle: pl.subtitle,
                                       leading: .thumb(id: pl.id, store: app.thumbs, placeholder: "music.note.list"))
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("플레이리스트에 추가")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "플레이리스트 검색")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("취소") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 플레이리스트/앨범 헤더: 제목 + 재생/셔플 버튼
private struct CollectionHeader: View {
    @ObservedObject var app: AppModel
    let title: String
    let subtitle: String?
    let enabled: Bool
    /// true 면 왼쪽에 앨범아트를 항상 표시(앨범 탭)
    var showsArt: Bool = false
    /// 재생 중에 이미 받아 둔 현재 곡 앨범아트(JPEG)
    var artJPEG: Data? = nil
    /// 앨범아트를 탭하면 호출(크게 보기)
    var onTapArt: (() -> Void)? = nil
    let onPlay: (_ shuffle: Bool) -> Void

    @State private var artImage: UIImage?

    var body: some View {
        Group {
            if showsArt {
                HStack(alignment: .center, spacing: 14) {
                    artView
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(2)
                        if let s = subtitle, !s.isEmpty {
                            Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 8) {
                            button("재생", icon: "play.fill", shuffle: false)
                            button("셔플", icon: "shuffle", shuffle: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 120)
            } else {
                VStack(spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    if let s = subtitle, !s.isEmpty {
                        Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 12) {
                        button("재생", icon: "play.fill", shuffle: false)
                        button("셔플", icon: "shuffle", shuffle: true)
                    }
                    .padding(.top, 8)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // 아트 데이터가 바뀔 때만 백그라운드에서 한 번 디코드
        .task(id: artJPEG) {
            let data = artJPEG
            artImage = await Task.detached(priority: .userInitiated) {
                data.flatMap { UIImage(data: $0) }
            }.value
        }
    }

    private var artView: some View {
        Group {
            if let artImage {
                Image(uiImage: artImage).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.06)
                    .overlay(Image(systemName: "music.note")
                        .font(.system(size: 32, weight: .thin))
                        .foregroundStyle(.secondary))
            }
        }
        .frame(width: 120, height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.1), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { onTapArt?() }
        .accessibilityLabel("앨범아트 크게 보기")
        .accessibilityAddTraits(.isButton)
    }

    private func button(_ title: String, icon: String, shuffle: Bool) -> some View {
        Button { onPlay(shuffle) } label: {
            Label(title, systemImage: icon)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .foregroundStyle(app.accent)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

private struct LibraryPlaceholder: View {
    let icon: String
    let text: String
    /// 실패 원인 진단(플레이어가 보내온 단계별 기록)
    var detail: String? = nil
    var retry: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 36, weight: .thin)).foregroundStyle(.secondary)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if let retry {
                    Button("다시 시도", action: retry).font(.footnote)
                }
                if let d = detail, !d.isEmpty {
                    Text(d)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        .textSelection(.enabled)
                        .padding(.top, 8)
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 플레이어(아이패드)와 리모컨의 build 가 다를 때 경고
private struct BuildMismatchBanner: View {
    let playerBuild: String?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text("아이패드 앱 build \(playerBuild ?? "3 이하") · 이 기기 build \(AppInfo.build)\n"
                 + "두 기기 모두 같은 build 로 다시 설치해야 앨범 목차 등이 동작합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// 목록 한 줄
private struct LibraryRow: View {
    enum Leading {
        case icon(String)
        case number(Int)
        case playing
        case art(Data?)
        /// 화면에 보일 때 플레이어에 요청해 받는 썸네일(placeholder: 없을 때 아이콘)
        case thumb(id: String, store: ThumbStore, placeholder: String)
    }

    let title: String
    var subtitle: String? = nil
    var duration: Double? = nil
    var leading: Leading
    var highlight: Color? = nil

    var body: some View {
        HStack(spacing: 12) {
            leadingView
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(highlight == nil ? .regular : .semibold))
                    .foregroundStyle(highlight ?? .white)
                    .lineLimit(1)
                if let s = subtitle, !s.isEmpty {
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let d = duration {
                Text(String(format: "%d:%02d", Int(d) / 60, Int(d) % 60))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var leadingView: some View {
        switch leading {
        case .icon(let name):
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.white.opacity(0.06))
                .frame(width: 40, height: 40)
                .overlay(Image(systemName: name).font(.system(size: 16)).foregroundStyle(.secondary))
        case .number(let n):
            Text("\(n)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
        case .playing:
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 14))
                .foregroundStyle(highlight ?? .white)
                .frame(width: 28, alignment: .trailing)
        case .art(let data):
            LibraryThumb(data: data)
        case .thumb(let id, let store, let placeholder):
            LazyLibraryThumb(id: id, store: store, placeholder: placeholder)
        }
    }
}

/// 지연 로딩 썸네일 — 행이 나타나면 요청하고, 도착하면 이 행만 갱신된다.
private struct LazyLibraryThumb: View {
    let id: String
    @ObservedObject var store: ThumbStore
    let placeholder: String
    var body: some View {
        LibraryThumb(data: store.data(for: id), placeholder: placeholder)
            .onAppear { store.request(id) }
    }
}

/// 목록 썸네일 — 아트 데이터가 바뀔 때만 1회 디코드
private struct LibraryThumb: View {
    let data: Data?
    var placeholder: String = "music.note"
    @State private var img: UIImage?
    var body: some View {
        Group {
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.06)
                    .overlay(Image(systemName: placeholder).font(.system(size: 16)).foregroundStyle(.secondary))
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: data) {
            let d = data
            img = await Task.detached(priority: .userInitiated) { d.flatMap { UIImage(data: $0) } }.value
        }
    }
}

/// 앨범아트 크게 보기. 카탈로그 고해상도 이미지가 있으면 받아서 보여주고, 그동안/없으면 현재 곡 아트를 표시.
private struct AlbumArtSheet: View {
    let title: String
    let subtitle: String?
    let artworkURL: URL?
    let fallbackJPEG: Data?

    @Environment(\.dismiss) private var dismiss
    @State private var fallback: UIImage?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Spacer(minLength: 0)
                artwork
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.6), radius: 20, y: 8)
                    .padding(.horizontal, 20)
                VStack(spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if let s = subtitle, !s.isEmpty {
                        Text(s).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 24)
                Spacer(minLength: 0)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
            }
            .padding(16)
            .accessibilityLabel("닫기")
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .preferredColorScheme(.dark)
        .task {
            let data = fallbackJPEG
            fallback = await Task.detached { data.flatMap { UIImage(data: $0) } }.value
        }
    }

    @ViewBuilder private var artwork: some View {
        if let artworkURL {
            AsyncImage(url: artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    fallbackView
                }
            }
        } else {
            fallbackView
        }
    }

    @ViewBuilder private var fallbackView: some View {
        if let fallback {
            Image(uiImage: fallback).resizable().scaledToFit()
        } else {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.white.opacity(0.06))
                .aspectRatio(1, contentMode: .fit)
                .overlay(Image(systemName: "music.note").font(.system(size: 60, weight: .thin))
                    .foregroundStyle(.secondary))
        }
    }
}

/// 전체 앨범(카탈로그) 수록곡을 현재 앨범 목록 자리에서 보여주고, 탭하면 재생한다.
private struct FullAlbumInlineList: View {
    let tracks: [CatalogArtworkFetcher.AlbumTrack]?
    let loading: Bool
    let currentTitle: String
    var accent: Color = .white
    var canPlay: Bool = false
    var onPlay: (CatalogArtworkFetcher.AlbumTrack) -> Void = { _ in }

    var body: some View {
        if loading && tracks == nil {
            VStack(spacing: 10) {
                ProgressView()
                Text("전체 앨범을 불러오는 중…").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let tracks, !tracks.isEmpty {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { idx, tr in
                        let cur = tr.title.lowercased() == currentTitle.lowercased()
                        let playable = canPlay && tr.storeID != nil
                        Button { if playable { onPlay(tr) } } label: {
                            HStack(spacing: 12) {
                                Text(tr.number.map { "\($0)" } ?? "\(idx + 1)")
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(cur ? accent : .secondary)
                                    .frame(width: 28, alignment: .trailing)
                                Text(tr.title)
                                    .font(.callout.weight(cur ? .semibold : .regular))
                                    .foregroundStyle(cur ? accent : .white)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                                if cur {
                                    Image(systemName: "speaker.wave.2.fill").font(.caption).foregroundStyle(accent)
                                } else if playable {
                                    Image(systemName: "play.circle").font(.system(size: 17)).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!playable)
                        .id(idx)
                    }
                    Text(canPlay ? "전체 \(tracks.count)곡 · 탭해서 재생" : "전체 \(tracks.count)곡")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .listStyle(.plain)
                .onAppear {
                    if let i = tracks.firstIndex(where: { $0.title.lowercased() == currentTitle.lowercased() }) {
                        proxy.scrollTo(i, anchor: .center)
                    }
                }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.stack").font(.system(size: 36, weight: .thin)).foregroundStyle(.secondary)
                Text("앨범 정보를 찾지 못했습니다.").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
