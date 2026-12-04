import SwiftUI

// 보관함 탭의 앨범 · 아티스트 · 곡 목록 (아이패드 보관함 전체)

/// 제목/부제 검색 (대소문자·로캘 무시)
private func browseFilter(_ items: [LibraryItem], _ query: String) -> [LibraryItem] {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return items }
    return items.filter {
        $0.title.localizedCaseInsensitiveContains(q) || ($0.subtitle?.localizedCaseInsensitiveContains(q) ?? false)
    }
}

/// 보관함 > 앨범: 탭하면 수록곡 화면
struct AlbumLibraryList: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let searchText: String

    private let request = LibraryRequest(category: .albumLibrary)

    var body: some View {
        LibraryLoadState(app: app, net: net, request: request) { list in
            let rows = browseFilter(list.items, searchText)
            if rows.isEmpty {
                LibraryPlaceholder(icon: "square.stack", text: searchText.isEmpty ? "앨범이 없습니다." : "검색 결과가 없습니다.")
            } else {
                List(rows) { item in
                    NavigationLink(value: LibraryCollectionRef(category: .albums, id: item.id,
                                                               title: item.title, subtitle: item.subtitle)) {
                        LibraryRow(title: item.title, subtitle: item.subtitle,
                                   leading: .thumb(id: item.id, store: app.thumbs, placeholder: "square.stack"))
                    }
                }
                .listStyle(.plain)
                .bottomClearance()
            }
        }
    }
}

/// 보관함 > 아티스트: 탭하면 그 아티스트의 곡 화면
struct ArtistLibraryList: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let searchText: String

    private let request = LibraryRequest(category: .artistLibrary)

    var body: some View {
        LibraryLoadState(app: app, net: net, request: request) { list in
            let rows = browseFilter(list.items, searchText)
            if rows.isEmpty {
                LibraryPlaceholder(icon: "music.mic", text: searchText.isEmpty ? "아티스트가 없습니다." : "검색 결과가 없습니다.")
            } else {
                List(rows) { item in
                    NavigationLink(value: LibraryCollectionRef(category: .artistLibrary, id: item.id,
                                                               title: item.title, subtitle: item.subtitle)) {
                        LibraryRow(title: item.title, subtitle: item.subtitle,
                                   leading: .thumb(id: item.id, store: app.thumbs, placeholder: "music.mic"))
                    }
                }
                .listStyle(.plain)
                .bottomClearance()
            }
        }
    }
}

/// 보관함 > 곡: 전체 곡 목록. 탭하면 그 곡부터 전체 곡 순서대로 재생.
struct SongLibraryList: View {
    @ObservedObject var app: AppModel
    @ObservedObject var net: MultipeerService
    let searchText: String

    private let request = LibraryRequest(category: .songLibrary)

    var body: some View {
        LibraryLoadState(app: app, net: net, request: request) { list in
            TrackList(app: app, accent: app.accent, currentTrack: app.currentTrackKey,
                      items: list.items, searchText: searchText, showNumbers: false,
                      totalCount: list.totalCount) { item in
                app.playLibrary(PlayLibraryRequest(category: .songLibrary, collectionID: "all", itemID: item.id))
            }
            .equatable()
        }
    }
}
