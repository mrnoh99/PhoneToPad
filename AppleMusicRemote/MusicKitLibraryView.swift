import SwiftUI
import MusicKit

/// 보관함 탭 — 리모컨의 MusicKit 로 내 Apple Music 보관함을 Music 앱처럼 보여준다.
/// 재생은 카탈로그 store ID 로 아이패드에 보낸다(카탈로그에 없는 로컬 파일은 재생 불가).
struct MusicKitLibraryView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService

    @State private var auth = MusicAuthorization.currentStatus

    enum Category: String, Hashable, CaseIterable {
        case playlists, artists, albums, songs
        var label: String {
            switch self {
            case .playlists: return "재생목록"
            case .artists: return "아티스트"
            case .albums: return "앨범"
            case .songs: return "노래"
            }
        }
        var icon: String {
            switch self {
            case .playlists: return "music.note.list"
            case .artists: return "music.mic"
            case .albums: return "square.stack"
            case .songs: return "music.note"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if auth != .authorized {
                    LibAuthPrompt(auth: $auth)
                } else {
                    List {
                        if !net.isConnected {
                            Text("아이패드(플레이어)가 연결되면 탭해서 재생할 수 있습니다.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(Category.allCases, id: \.self) { cat in
                            NavigationLink(value: cat) {
                                Label(cat.label, systemImage: cat.icon).font(.callout)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("보관함")
            .navigationDestination(for: Category.self) { LibraryCategoryView(app: app, net: net, category: $0) }
            .navigationDestination(for: Album.self) { CollectionDetail(app: app, net: net, source: .album($0)) }
            .navigationDestination(for: Playlist.self) { CollectionDetail(app: app, net: net, source: .playlist($0)) }
            .navigationDestination(for: Artist.self) { ArtistDetail(app: app, net: net, artist: $0) }
        }
        .task { if auth == .notDetermined { auth = await MusicAuthorization.request() } }
    }
}

// MARK: - store ID 추출 (playParameters → 카탈로그 ID)

enum LibraryStoreID {
    private struct PP: Decodable { let id: String?; let catalogId: String?; let catalogID: String? }
    static func of(_ params: PlayParameters?) -> String? {
        guard let params, let data = try? JSONEncoder().encode(params),
              let pp = try? JSONDecoder().decode(PP.self, from: data) else { return nil }
        return pp.catalogId ?? pp.catalogID ?? pp.id
    }
}

// MARK: - 카테고리 목록

private struct LibraryCategoryView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let category: MusicKitLibraryView.Category

    @State private var playlists: [Playlist] = []
    @State private var albums: [Album] = []
    @State private var artists: [Artist] = []
    @State private var songs: [Song] = []
    @State private var songStoreIDs: [String] = []
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    switch category {
                    case .playlists:
                        ForEach(playlists) { pl in
                            NavigationLink(value: pl) {
                                LibRowView(title: pl.name, subtitle: pl.curatorName,
                                           artURL: pl.artwork?.url(width: 120, height: 120), chevron: true)
                            }
                        }
                    case .albums:
                        ForEach(albums) { al in
                            NavigationLink(value: al) {
                                LibRowView(title: al.title, subtitle: al.artistName,
                                           artURL: al.artwork?.url(width: 120, height: 120), chevron: true)
                            }
                        }
                    case .artists:
                        ForEach(artists) { ar in
                            NavigationLink(value: ar) {
                                LibRowView(title: ar.name, subtitle: nil, artURL: nil, chevron: true)
                            }
                        }
                    case .songs:
                        ForEach(Array(songs.enumerated()), id: \.offset) { _, s in
                            let sid = LibraryStoreID.of(s.playParameters)
                            Button {
                                if let sid { playSongs(start: sid) }
                            } label: {
                                LibRowView(title: s.title, subtitle: s.artistName,
                                           artURL: s.artwork?.url(width: 100, height: 100), chevron: false,
                                           playable: sid != nil)
                            }
                            .buttonStyle(.plain)
                            .disabled(!net.isConnected || sid == nil)
                        }
                    }
                }
                .listStyle(.plain)
                .overlay { if isEmpty { LibPlaceholder(text: "보관함이 비어 있습니다.") } }
            }
        }
        .navigationTitle(category.label)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var isEmpty: Bool {
        switch category {
        case .playlists: return playlists.isEmpty
        case .albums: return albums.isEmpty
        case .artists: return artists.isEmpty
        case .songs: return songs.isEmpty
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            switch category {
            case .playlists:
                var r = MusicLibraryRequest<Playlist>(); r.limit = 100
                playlists = Array(try await r.response().items)
            case .albums:
                var r = MusicLibraryRequest<Album>(); r.limit = 150
                albums = Array(try await r.response().items)
            case .artists:
                var r = MusicLibraryRequest<Artist>(); r.limit = 150
                artists = Array(try await r.response().items)
            case .songs:
                var r = MusicLibraryRequest<Song>(); r.limit = 200
                songs = Array(try await r.response().items)
                songStoreIDs = songs.compactMap { LibraryStoreID.of($0.playParameters) }
            }
        } catch { /* 빈 상태 유지 */ }
    }

    private func playSongs(start: String) {
        guard !songStoreIDs.isEmpty else { return }
        app.playLibrary(PlayLibraryRequest(category: .albums,
                                           itemID: "store:\(start)",
                                           storeIDs: Array(songStoreIDs.prefix(300))))
    }
}

// MARK: - 앨범/플레이리스트 상세 (수록곡 + 재생)

private struct CollectionDetail: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService

    enum Source { case album(Album); case playlist(Playlist) }
    let source: Source

    @State private var title = ""
    @State private var tracks: [Track] = []
    @State private var storeIDs: [String] = []
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tracks.isEmpty {
                LibPlaceholder(text: "곡을 찾지 못했습니다.")
            } else {
                List {
                    if !storeIDs.isEmpty {
                        Button {
                            app.playLibrary(PlayLibraryRequest(category: .albums,
                                                               storeIDs: Array(storeIDs.prefix(300))))
                        } label: { Label("재생", systemImage: "play.fill").font(.callout.weight(.semibold)) }
                        .disabled(!net.isConnected)
                    }
                    ForEach(Array(tracks.enumerated()), id: \.offset) { _, tr in
                        let sid = LibraryStoreID.of(tr.playParameters)
                        Button { if let sid { playFrom(sid) } } label: {
                            LibRowView(title: tr.title, subtitle: tr.artistName,
                                       artURL: tr.artwork?.url(width: 100, height: 100), chevron: false,
                                       playable: sid != nil)
                        }
                        .buttonStyle(.plain)
                        .disabled(!net.isConnected || sid == nil)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            switch source {
            case .album(let album):
                title = album.title
                let d = try await album.with([.tracks])
                setTracks(Array(d.tracks ?? []))
            case .playlist(let pl):
                title = pl.name
                let d = try await pl.with([.tracks])
                setTracks(Array(d.tracks ?? []))
            }
        } catch { tracks = [] }
    }

    private func setTracks(_ t: [Track]) {
        tracks = t
        storeIDs = t.compactMap { LibraryStoreID.of($0.playParameters) }
    }

    private func playFrom(_ storeID: String) {
        guard !storeIDs.isEmpty else { return }
        app.playLibrary(PlayLibraryRequest(category: .albums,
                                           itemID: "store:\(storeID)",
                                           storeIDs: Array(storeIDs.prefix(300))))
    }
}

// MARK: - 아티스트 → 앨범 목록

private struct ArtistDetail: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let artist: Artist

    @State private var albums: [Album] = []
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if albums.isEmpty {
                LibPlaceholder(text: "앨범을 찾지 못했습니다.")
            } else {
                List(albums) { al in
                    NavigationLink(value: al) {
                        LibRowView(title: al.title, subtitle: al.artistName,
                                   artURL: al.artwork?.url(width: 120, height: 120), chevron: true)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            loading = true
            defer { loading = false }
            if let d = try? await artist.with([.albums]) { albums = Array(d.albums ?? []) }
        }
    }
}

// MARK: - 공용 행/플레이스홀더

private struct LibRowView: View {
    let title: String
    var subtitle: String? = nil
    var artURL: URL? = nil
    var chevron: Bool = false
    var playable: Bool = true

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: artURL) { phase in
                if let img = phase.image { img.resizable().scaledToFill() }
                else { Color.white.opacity(0.06).overlay(Image(systemName: "music.note").font(.system(size: 14)).foregroundStyle(.secondary)) }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout).foregroundStyle(.white).lineLimit(1)
                if let s = subtitle, !s.isEmpty {
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            } else if playable {
                Image(systemName: "play.circle").font(.system(size: 17)).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct LibPlaceholder: View {
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.list").font(.system(size: 36, weight: .thin)).foregroundStyle(.secondary)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LibAuthPrompt: View {
    @Binding var auth: MusicAuthorization.Status
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.house.fill").font(.system(size: 44, weight: .thin)).foregroundStyle(.pink)
            Text("보관함을 보려면 Apple Music 접근을 허용하세요.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Apple Music 허용") { Task { auth = await MusicAuthorization.request() } }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(32)
    }
}
