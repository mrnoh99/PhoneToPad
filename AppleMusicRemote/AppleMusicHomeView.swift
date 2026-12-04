import SwiftUI
import MusicKit

/// 홈/새로운 음악/검색 공용 브라우즈 모드
enum AppleMusicBrowseMode {
    case home, new, search
    var title: String {
        switch self {
        case .home: return "홈"
        case .new: return "새로운 음악"
        case .search: return "검색"
        }
    }
}

/// Apple Music 홈 / 새로운 음악 / 검색 탭 (MusicKit). 항목 탭 → 아이패드에서 store ID 로 재생.
struct AppleMusicHomeView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    var mode: AppleMusicBrowseMode = .home

    @State private var auth = MusicAuthorization.currentStatus
    @State private var searchText = ""
    @State private var showDiag = false
    @State private var homeSections: [HomeSection] = []
    @State private var searchSections: [HomeSection] = []
    @State private var loading = false
    @State private var errorText: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var selectedPlaylist: Playlist?

    @Environment(\.openURL) private var openURL

    private var sections: [HomeSection] {
        if mode == .search {
            // 검색어 없으면 둘러보기(차트) 표시, 있으면 검색 결과
            return searchText.trimmingCharacters(in: .whitespaces).isEmpty ? homeSections : searchSections
        }
        return homeSections
    }

    var body: some View {
        NavigationStack {
            Group {
                if auth != .authorized {
                    authPrompt
                } else if loading && sections.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Apple Music 를 불러오는 중…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorText, sections.isEmpty {
                    placeholder(icon: "exclamationmark.triangle", text: errorText)
                } else if sections.isEmpty {
                    placeholder(icon: "magnifyingglass",
                                text: mode == .search
                                    ? (searchText.isEmpty ? "검색어를 입력하세요." : "검색 결과가 없습니다.")
                                    : "표시할 항목이 없습니다.")
                } else {
                    List {
                        if !net.isConnected {
                            Text("아이패드(플레이어)가 연결되면 탭해서 재생할 수 있습니다.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(sections) { section in
                            Section(section.title) {
                                ForEach(section.rows) { row in
                                    Button { row.play() } label: { HomeRowView(row: row) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .bottomClearance()   // 미니플레이어에 마지막 항목이 가려지지 않게 하단 여유
                    .refreshable { await loadHome() }
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showDiag) { DiagnosticsView(app: app, net: net) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if net.isConnected, !net.connectedPeerNames.isEmpty {
                            Text("연결: \(net.connectedPeerNames.joined(separator: ", "))")
                        } else {
                            Text(net.statusDetail)
                        }
                        if net.isConnected, !net.netSummaryLines.isEmpty {
                            Divider()
                            ForEach(net.netSummaryLines, id: \.self) { Text($0) }
                        }
                        Divider()
                        Button { showDiag = true } label: { Label("연결 진단", systemImage: "stethoscope") }
                        Button { net.rescan() } label: { Label("다시 검색", systemImage: "arrow.clockwise") }
                        Button(role: .destructive) { app.resetRole() } label: {
                            Label("역할 변경", systemImage: "arrow.left.arrow.right")
                        }
                    } label: {
                        Image(systemName: net.isConnected ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                            .foregroundStyle(net.isConnected ? .green : .secondary)
                    }
                }
            }
            .searchableIf(mode == .search, text: $searchText)
            .sheet(item: $selectedPlaylist) { pl in
                PlaylistTracksSheet(playlist: pl, app: app, net: net)
            }
        }
        .task { if auth == .authorized, homeSections.isEmpty { await loadHome() } }
        .onChange(of: searchText) { _, q in scheduleSearch(q) }
    }

    // MARK: - 권한

    private var authPrompt: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.house.fill").font(.system(size: 44, weight: .thin)).foregroundStyle(.pink)
            Text("Apple Music 홈·검색을 쓰려면\nApple Music 접근을 허용하세요.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Apple Music 허용") {
                Task {
                    auth = await MusicAuthorization.request()
                    if auth == .authorized { await loadHome() }
                }
            }
            .buttonStyle(.borderedProminent)
            if auth == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Button("설정 열기") { openURL(url) }.font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    // MARK: - 데이터 로드

    private func loadHome() async {
        loading = true; errorText = nil
        defer { loading = false }
        do {
            // 홈 = 개인화 추천(For You), 새로운 음악/검색 둘러보기 = 차트
            homeSections = mode == .home ? try await loadRecommendations() : try await loadCharts()
        } catch {
            errorText = "Apple Music 를 불러오지 못했습니다. (구독·네트워크 확인)"
        }
    }

    /// For You — 개인화 추천 섹션 (사용자 계정 기반)
    private func loadRecommendations() async throws -> [HomeSection] {
        var req = MusicPersonalRecommendationsRequest()
        req.limit = 12
        let resp = try await req.response()
        var result: [HomeSection] = []
        for rec in resp.recommendations {
            var rows: [HomeRow] = []
            rows += rec.playlists.map(playlistRow)
            rows += rec.albums.map(albumRow)
            if !rows.isEmpty { result.append(HomeSection(title: rec.title ?? "추천", rows: rows)) }
        }
        // 추천이 비어 있으면(미구독 등) 차트로 폴백
        return result.isEmpty ? try await loadCharts() : result
    }

    /// 인기 차트 (앨범/플레이리스트/노래)
    private func loadCharts() async throws -> [HomeSection] {
        var req = MusicCatalogChartsRequest(kinds: [.mostPlayed], types: [Album.self, Playlist.self, Song.self])
        req.limit = 16
        let resp = try await req.response()
        var result: [HomeSection] = []
        for chart in resp.albumCharts {
            result.append(HomeSection(title: chart.title, rows: chart.items.map(albumRow)))
        }
        for chart in resp.playlistCharts {
            result.append(HomeSection(title: chart.title, rows: chart.items.map(playlistRow)))
        }
        for chart in resp.songCharts {
            result.append(HomeSection(title: chart.title, rows: chart.items.map(songRow)))
        }
        return result
    }

    private func scheduleSearch(_ query: String) {
        searchTask?.cancel()
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { searchSections = []; return }
        guard auth == .authorized else { return }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            await runSearch(term)
        }
    }

    private func runSearch(_ term: String) async {
        do {
            var req = MusicCatalogSearchRequest(term: term, types: [Song.self, Album.self, Playlist.self])
            req.limit = 20
            let resp = try await req.response()
            var result: [HomeSection] = []
            if !resp.albums.isEmpty { result.append(HomeSection(title: "앨범", rows: resp.albums.map(albumRow))) }
            if !resp.songs.isEmpty { result.append(HomeSection(title: "노래", rows: resp.songs.map(songRow))) }
            if !resp.playlists.isEmpty { result.append(HomeSection(title: "플레이리스트", rows: resp.playlists.map(playlistRow))) }
            if !Task.isCancelled { searchSections = result }
        } catch {
            if !Task.isCancelled { searchSections = [] }
        }
    }

    // MARK: - 행 생성

    private func albumRow(_ a: Album) -> HomeRow {
        HomeRow(id: "al-\(a.id.rawValue)", title: a.title, subtitle: a.artistName,
                artworkURL: a.artwork?.url(width: 120, height: 120)) { playAlbum(a) }
    }

    private func songRow(_ s: Song) -> HomeRow {
        HomeRow(id: "so-\(s.id.rawValue)", title: s.title, subtitle: s.artistName,
                artworkURL: s.artwork?.url(width: 120, height: 120)) { playSong(s) }
    }

    private func playlistRow(_ p: Playlist) -> HomeRow {
        HomeRow(id: "pl-\(p.id.rawValue)", title: p.name, subtitle: p.curatorName ?? "플레이리스트",
                artworkURL: p.artwork?.url(width: 120, height: 120)) {
            selectedPlaylist = p   // 수록곡을 펼쳐 그중 한 곡을 골라 재생
        }
    }

    // MARK: - 재생(아이패드로 전송)

    private func playAlbum(_ a: Album) {
        app.playLibrary(PlayLibraryRequest(category: .albums, collectionID: "store:\(a.id.rawValue)"))
    }

    private func playSong(_ s: Song) {
        Task {
            let albumID = (try? await s.with([.albums]))?.albums?.first?.id.rawValue
            await MainActor.run {
                guard let albumID else { return }
                app.playLibrary(PlayLibraryRequest(category: .albums,
                                                   collectionID: "store:\(albumID)",
                                                   itemID: "store:\(s.id.rawValue)"))
            }
        }
    }

    private func placeholder(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 36, weight: .thin)).foregroundStyle(.secondary)
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

// MARK: - 모델 / 행 뷰

private struct HomeSection: Identifiable {
    let id = UUID()
    let title: String
    let rows: [HomeRow]
}

private struct HomeRow: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let play: () -> Void
}

private struct HomeRowView: View {
    let row: HomeRow

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: row.artworkURL) { phase in
                if let img = phase.image {
                    img.resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.06)
                        .overlay(Image(systemName: "music.note").font(.system(size: 16)).foregroundStyle(.secondary))
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.callout).foregroundStyle(.white).lineLimit(1)
                if !row.subtitle.isEmpty {
                    Text(row.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle").font(.system(size: 18)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// 플레이리스트 수록곡을 펼쳐 보여주고, 한 곡을 고르면 아이패드에서 재생한다(곡의 앨범을 store 큐로).
private struct PlaylistTracksSheet: View {
    let playlist: Playlist
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService

    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [Track] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("수록곡을 불러오는 중…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if tracks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note.list").font(.system(size: 36, weight: .thin)).foregroundStyle(.secondary)
                        Text("수록곡을 찾지 못했습니다.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if !net.isConnected {
                            Text("아이패드(플레이어)가 연결되면 탭해서 재생할 수 있습니다.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                            Button { play(track) } label: { row(track, index: idx) }
                                .buttonStyle(.plain)
                                .disabled(!net.isConnected || !isSong(track))
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(playlist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    private func load() async {
        do {
            let detailed = try await playlist.with([.tracks])
            tracks = Array(detailed.tracks ?? [])
        } catch {
            tracks = []
        }
        loading = false
    }

    private func isSong(_ track: Track) -> Bool {
        if case .song = track { return true }
        return false
    }

    private func row(_ track: Track, index: Int) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.artwork?.url(width: 100, height: 100)) { phase in
                if let img = phase.image { img.resizable().scaledToFill() }
                else { Color.white.opacity(0.06).overlay(Image(systemName: "music.note").font(.system(size: 14)).foregroundStyle(.secondary)) }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.callout).foregroundStyle(.white).lineLimit(1)
                Text(track.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if isSong(track) {
                Image(systemName: "play.circle").font(.system(size: 17)).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private func play(_ track: Track) {
        guard case .song(let song) = track else { return }
        // 플레이리스트 전곡을 store 큐로 넣고, 고른 곡부터 재생
        let storeIDs = tracks.compactMap { t -> String? in
            if case .song(let s) = t { return s.id.rawValue }
            return nil
        }
        guard !storeIDs.isEmpty else { return }
        app.playLibrary(PlayLibraryRequest(category: .albums,
                                           itemID: "store:\(song.id.rawValue)",
                                           storeIDs: Array(storeIDs.prefix(300))))
    }
}

extension View {
    /// active 일 때만 검색 바를 붙인다.
    @ViewBuilder func searchableIf(_ active: Bool, text: Binding<String>) -> some View {
        if active {
            self.searchable(text: text, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Apple Music 검색")
        } else {
            self
        }
    }
}
