import SwiftUI

// 재생 대기열 화면 · 곡 ⋯ 메뉴 · 플레이리스트 선택 시트 (MusicLibraryView.swift 에서 분리)

/// 재생 대기열 화면 (#5): 이 컬렉션의 수록곡을 큐처럼 보여주고 반복/셔플을 Apple Music 처럼 조작.
/// iOS 공개 API 로는 시스템 재생 큐를 읽을 수 없어, "재생될 곡 목록" 을 큐로 보여준다.
struct QueueView: View {
    @ObservedObject var app: AppModel
    let title: String
    let items: [LibraryItem]
    /// (곡 or nil=처음부터, 셔플) → 재생
    let onPlay: (LibraryItem?, Bool?) -> Void
    @Environment(\.dismiss) private var dismiss
    /// 끌어다 놓을 때 위쪽에 표시선을 그릴 대상 곡
    @State private var dropTarget: String?

    private var shuffleOn: Bool { (app.nowPlaying?.shuffleMode ?? 0) != 0 }
    private var repeatMode: Int { app.nowPlaying?.repeatMode ?? 0 }
    private var repeatLabel: String {
        switch repeatMode { case 1: return "한 곡 반복"; case 2: return "전체 반복"; default: return "반복 안 함" }
    }
    private var repeatIcon: String { repeatMode == 1 ? "repeat.1" : "repeat" }

    /// 이 앱이 관리하는 대기열에서 '지금 곡부터' 남은 항목. 현재 곡을 못 찾으면 전체.
    private var managedRows: [QueueEntry] {
        // 현재 곡이 기록된 큐에 없으면(다른 곡을 재생 중) 낡은 큐 전체를 보여주지 않는다
        QueueLogic.upcoming(app.appQueue, cur: app.queueCurrent)
    }
    private func isCurrent(_ e: QueueEntry) -> Bool {
        app.queueCurrent.matches(e.id)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 반복 / 셔플 토글 (현재 재생에 바로 적용)
                HStack(spacing: 12) {
                    toggle(title: repeatLabel, icon: repeatIcon, on: repeatMode != 0) {
                        app.toggleRemoteRepeat()
                    }
                    toggle(title: "셔플", icon: "shuffle", on: shuffleOn) {
                        app.toggleRemoteShuffle()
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
                                HStack(spacing: 0) {
                                    LibraryRow(title: e.title, subtitle: e.artist,
                                               leading: isCurrent(e) ? .playing : .icon("music.note"),
                                               highlight: isCurrent(e) ? app.themeAccent : nil)
                                    // 이동 손잡이(≡): 끌어서 순서를 바꾼다. 재생 중인 곡은 옮기지 않는다.
                                    if !isCurrent(e) {
                                        Image(systemName: "line.3.horizontal")
                                            .font(.body)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                            .draggable(e.id) {
                                                Text(e.title).padding(8).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                                            }
                                            .accessibilityLabel("순서 이동")
                                    }
                                }
                                .overlay(alignment: .top) {
                                    if dropTarget == e.id { Rectangle().fill(app.themeAccent).frame(height: 2) }
                                }
                                // 이 곡 위치로 끌어다 놓으면 그 자리로 옮긴다(맨 앞의 재생 중인 곡 위로는 갈 수 없다)
                                .dropDestination(for: String.self) { dropped, _ in
                                    guard let moving = dropped.first else { return false }
                                    var ids = managedRows.map(\.id)
                                    guard let from = ids.firstIndex(of: moving), from > 0,
                                          let to = ids.firstIndex(of: e.id), from != to else { return false }
                                    let item = ids.remove(at: from)
                                    ids.insert(item, at: min(max(to, 1), ids.count))
                                    app.editQueue(ids)
                                    return true
                                } isTargeted: { targeted in
                                    if targeted { dropTarget = e.id } else if dropTarget == e.id { dropTarget = nil }
                                }
                                .deleteDisabled(isCurrent(e))   // 재생 중인 곡은 지우지 않는다
                            }
                            .onDelete { offsets in
                                var ids = managedRows.map(\.id)
                                ids.remove(atOffsets: offsets)
                                app.editQueue(ids)
                            }
                        } header: {
                            Text("재생 대기열 (\(managedRows.count)곡)")
                        } footer: {
                            Text("이 앱에서 시작한 재생과 '다음에 재생'으로 추가한 곡을 보여줍니다. 오른쪽 ≡ 를 끌어 순서를 바꾸고, 왼쪽으로 밀어 지울 수 있습니다. Music 앱에서 직접 바꾼 대기열은 반영되지 않습니다.")
                        }
                    }
                    .listStyle(.plain)
                } else if items.isEmpty {
                    LibraryPlaceholder(icon: "music.note.list",
                                       text: "표시할 대기열이 없습니다. 이 앱에서 재생을 시작하거나 '다음에 재생'을 추가하면 여기에 나옵니다. (Music 앱에서 직접 재생한 곡의 대기열은 볼 수 없습니다.)")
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
            .onDisappear { app.flushQueueEdit() }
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

/// 곡 행 오른쪽의 ⋯ 메뉴 (Apple Music 처럼): 재생 큐에 추가 / 플레이리스트에 추가 / 앨범으로 이동
struct TrackMenu: View {
    @ObservedObject var app: AppModel
    let item: LibraryItem
    @State private var showPlaylistPicker = false

    var body: some View {
        Menu {
            TrackActions(app: app, item: item) {
                app.requestLibrary(.playlistTree)   // 목록이 없으면 받아 둔다
                showPlaylistPicker = true
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("\(item.title) 메뉴")
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showPlaylistPicker) {
            PlaylistPickerSheet(app: app, song: item)
        }
    }
}

/// 곡 한 개에 대한 동작 항목 — ⋯ 메뉴와 행 길게 누르기(컨텍스트 메뉴)가 같은 항목을 쓴다.
struct TrackActions: View {
    let app: AppModel
    let item: LibraryItem
    /// "플레이리스트에 추가" — 선택 시트는 호출한 쪽이 띄운다
    let onAddToPlaylist: () -> Void

    var body: some View {
        Button {
            app.enqueue(itemID: item.id, title: item.title, next: true)
        } label: { Label("다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button {
            app.enqueue(itemID: item.id, title: item.title, next: false)
        } label: { Label("맨 뒤에 재생", systemImage: "text.line.last.and.arrowtriangle.forward") }

        Divider()
        Button(action: onAddToPlaylist) { Label("플레이리스트에 추가", systemImage: "text.badge.plus") }
        if let sid = item.favoriteStoreID {
            // '좋아하는 음악' 목록을 받았으면 상태를 알아 맞는 항목 하나만, 아직 모르면 추가·해제를 둘 다 보여 준다.
            // 해제는 Apple Music API 가 지원하지 않아 메뉴에서 뺐다(이미 즐겨찾기인 곡에는 추가 항목을 보이지 않는다)
            let isFav = app.isFavorite(item: item)
            if !isFav {
                Button { app.setFavorite(storeID: sid, loved: true, title: item.title) } label: {
                    Label("즐겨찾기에 추가", systemImage: "star")
                }
            }
        }

        if let albumID = item.albumID {
            Button {
                // 곡의 부제는 "아티스트 · 앨범" 형태라 아티스트 부분만 넘긴다(전체 앨범 보기의 카탈로그 검색용)
                app.pendingAlbumNav = LibraryCollectionRef(
                    category: .albums, id: albumID,
                    title: item.albumTitle ?? "앨범",
                    subtitle: item.subtitle?.components(separatedBy: " · ").first)
            } label: { Label("앨범으로 이동", systemImage: "square.stack") }
        }
    }
}

/// "플레이리스트에 추가" 대상 선택 시트 — 사용자 플레이리스트 목록(폴더 제외).
struct PlaylistPickerSheet: View {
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
                                       text: searchText.isEmpty ? "표시할 플레이리스트가 없습니다." : "검색 결과가 없습니다.")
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

/// 곡 행 맨 앞의 별: 켜짐(노란 ★) / 꺼짐(흐린 ☆). 누르면 즐겨찾기를 켜고 끈다. 폭을 좁게(20pt) 둔다.
/// Apple Music 곡 ID 가 없는 곡(로컬 파일)은 켜고 끌 수 없어 흐리게 비활성으로 보인다.
struct FavoriteStar: View {
    let app: AppModel
    let item: LibraryItem
    /// 켜짐 여부는 호출한 쪽이 계산해 넘긴다. 이 뷰 안에서 app 의 상태를 읽으면(app 은 관찰하지 않는다) 입력이 같다는 이유로
    /// 다시 그려지지 않아, 별을 눌러도 화면을 나갔다 돌아올 때까지 모양이 바뀌지 않았다.
    let on: Bool

    var body: some View {
        let sid = item.favoriteStoreID
        Button {
            if let sid { app.toggleFavorite(item: item, storeID: sid) }
        } label: {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 11))
                .foregroundStyle(on ? Color.yellow : Color.white.opacity(0.28))
                .frame(width: 20, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sid == nil)
        .opacity(sid == nil && !on ? 0.25 : 1)
        .accessibilityLabel(on ? "즐겨찾기 해제" : "즐겨찾기에 추가")
    }
}
