import SwiftUI
import UIKit

/// 플레이어 모드(주로 아이패드) — iPad Music 앱과 동일한 Now Playing UX.
/// 리모컨과 달리 컨트롤은 **로컬에서 직접** systemMusicPlayer 를 제어하고, Music/Classical 선택을 제공한다.
/// 재생 출력: 이 아이패드의 Music → USB DAC → Marantz SACD 30n.
struct PlayerView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var music: MusicController
    @ObservedObject var net: MultipeerService

    @State private var volume: Float = 0.5
    @State private var draggingVolume = false
    @State private var playOverride: Bool?
    @State private var showLyrics = false
    @State private var showDiag = false
    @State private var showDetail = false

    private var isPlaying: Bool { playOverride ?? music.current?.isPlaying ?? false }
    private var shuffleOn: Bool { (app.nowPlaying?.shuffleMode ?? 0) == 1 }
    private var repeatMode: Int { app.nowPlaying?.repeatMode ?? 0 }
    private var hasTrack: Bool {
        guard let np = app.nowPlaying else { return false }
        return !np.title.isEmpty && np.title != "재생 중인 곡 없음"
    }
    private var statusColor: Color {
        if net.isConnected { return .green }
        if net.statusDetail.contains("연결 중") || net.statusDetail.contains("발견")
            || net.statusDetail.contains("검색") || net.statusDetail.contains("다시") { return .orange }
        return .red
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [app.themeAccent.opacity(0.55), app.themeAccent.opacity(0.12), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: app.themeAccent)

            GeometryReader { geo in
                if geo.size.width > 740 && geo.size.width > geo.size.height {
                    wideLayout(geo)
                } else {
                    verticalLayout(geo)
                }
            }
        }
        .sheet(isPresented: $showLyrics) { LyricsSheet(app: app) }
        .sheet(isPresented: $showDetail) { DetailSheet(app: app) }
        .sheet(isPresented: $showDiag) { DiagnosticsView(app: app, net: net) }
        // 곡이 바뀌거나 화면이 열리면 별표(즐겨찾기) 상태를 확인한다
        .onChange(of: app.nowPlaying?.storeID) { _, new in
            if let new, !new.isEmpty { app.requestFavorite(storeID: new) }
        }
        .onAppear {
            if let sid = app.nowPlaying?.storeID, !sid.isEmpty { app.requestFavorite(storeID: sid) }
        }
        .onChange(of: music.current?.volume) { _, newValue in
            if let v = newValue, !draggingVolume { volume = v }
        }
        .onChange(of: music.current?.isPlaying) { _, _ in playOverride = nil }
        // 볼륨 제어용 MPVolumeView 를 (거의 안 보이게) 뷰 계층에 얹는다.
        .background(VolumeMountView(controller: app.volume).frame(width: 1, height: 1))
        // 화면 자동 잠금 끄기(백그라운드로 가면 연결이 끊기므로)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            volume = music.current?.volume ?? app.volume.currentVolume
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: - 레이아웃

    private func verticalLayout(_ geo: GeometryProxy) -> some View {
        let compact = geo.size.height < 740
        let artFull = max(150, min(geo.size.width - 64, geo.size.height * (compact ? 0.38 : 0.46)))
        let playIcon: CGFloat = compact ? 44 : 52
        let sideIcon: CGFloat = compact ? 28 : 32
        let colWidth: CGFloat = geo.size.width > 600 ? 600 : 520

        return VStack(spacing: compact ? 12 : 18) {
            classicalWordmark
            sourcePicker
            if !net.isConnected { disconnectedBanner }
            Spacer(minLength: 0)
            artwork(size: artFull)
            titleRow
            ProgressBar(app: app, accent: .white).opacity(app.playback != nil ? 1 : 0)
            transport(playIcon: playIcon, sideIcon: sideIcon)
            volumeRow
            NextUpRow(app: app)
            bottomRow
            Spacer(minLength: 0)
        }
        .padding(.horizontal, compact ? 20 : 28)
        .padding(.top, compact ? 10 : 16)
        .padding(.bottom, compact ? 6 : 12)
        .frame(maxWidth: colWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func wideLayout(_ geo: GeometryProxy) -> some View {
        let artSize = min(geo.size.height * 0.72, geo.size.width * 0.42)
        return HStack(spacing: 52) {
            artwork(size: artSize)
            VStack(spacing: 22) {
                classicalWordmark
                sourcePicker
                if !net.isConnected { disconnectedBanner }
                Spacer(minLength: 0)
                titleRow
                ProgressBar(app: app, accent: .white).opacity(app.playback != nil ? 1 : 0)
                transport(playIcon: 58, sideIcon: 36)
                volumeRow
                NextUpRow(app: app)
                bottomRow
                Spacer(minLength: 0)
            }
            .frame(maxWidth: 560)
        }
        .padding(.horizontal, 56)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Music / Classical 선택

    @ViewBuilder private var classicalWordmark: some View {
        if app.isClassical {
            Text("Classical")
                .font(.system(.subheadline, design: .serif).weight(.semibold))
                .tracking(3)
                .foregroundStyle(.white.opacity(0.92))
        }
    }

    private var sourcePicker: some View {
        Picker("", selection: Binding(get: { app.musicSource },
                                      set: { app.selectMusicSource($0) })) {
            ForEach(MusicAppSource.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 280)
    }

    // MARK: - 앨범아트

    private func artwork(size: CGFloat) -> some View {
        let scale: CGFloat = isPlaying ? 1 : 0.82
        return Group {
            if hasTrack {
                AlbumArtView(data: app.nowPlaying?.artworkJPEG)
            } else {
                emptyArt(size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .scaleEffect(scale)
        .shadow(color: .black.opacity(isPlaying ? 0.45 : 0), radius: isPlaying ? 22 : 0, y: 12)
        .animation(.spring(response: 0.42, dampingFraction: 0.72), value: isPlaying)
    }

    private func emptyArt(size: CGFloat) -> some View {
        ZStack {
            Color.white.opacity(0.06)
            VStack(spacing: 10) {
                Image(systemName: "music.note").font(.system(size: 44, weight: .thin)).foregroundStyle(.white.opacity(0.5))
                if Platform.needsMacCatalystForNowPlaying {
                    Text("Mac 플레이어는 My Mac (Mac Catalyst)로 실행해야 곡 정보를 읽습니다.")
                        .font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center).padding(.horizontal, 12)
                } else {
                    Text(net.isConnected ? "\(app.musicSource.label) 앱에서 재생을 시작하세요" : "리모컨(아이폰) 연결을 기다리는 중")
                        .font(.caption).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).padding(.horizontal, 12)
                }
            }
        }
    }

    // MARK: - 제목/아티스트 + ⋯

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(app.nowPlaying?.title ?? "재생 중인 곡 없음")
                    .font(.title3.bold()).foregroundStyle(.white).lineLimit(1)
                if let artist = app.nowPlaying?.artist, !artist.isEmpty {
                    Text(artist).font(.title3).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            // 별표: 즐겨찾기(좋아하는 음악)에 추가/해제 — 이 아이패드의 Apple Music 계정. 카탈로그 곡 ID 가 있는 곡만.
            if let sid = app.nowPlaying?.storeID, !sid.isEmpty {
                let loved = app.isFavorite(sid, itemID: app.nowPlaying?.itemID)
                Button { app.toggleFavorite(storeID: sid, title: app.nowPlaying?.title) } label: {
                    Image(systemName: loved ? "star.fill" : "star")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(loved ? Color.yellow : Color.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loved ? "즐겨찾기 해제" : "즐겨찾기에 추가")
            }
            Menu {
                Button { app.togglePlayerShuffle() } label: {
                    Label(shuffleOn ? "셔플 끄기" : "셔플 켜기", systemImage: "shuffle")
                }
                Button { app.togglePlayerRepeat() } label: {
                    Label(repeatLabel, systemImage: repeatMode == 1 ? "repeat.1" : "repeat")
                }
                Divider()
                Button { showDetail = true } label: { Label("상세 정보", systemImage: "info.circle") }
                Button { showLyrics = true } label: { Label("가사", systemImage: "quote.bubble") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.18)))
            }
        }
    }

    private var repeatLabel: String {
        switch repeatMode {
        case 1: return "반복: 한 곡"
        case 2: return "반복: 전체"
        default: return "반복 켜기"
        }
    }

    // MARK: - 트랜스포트 (로컬 직접 제어)

    private func transport(playIcon: CGFloat, sideIcon: CGFloat) -> some View {
        HStack(spacing: 0) {
            transportButton("backward.fill", size: sideIcon) { app.stepBack() }
            Spacer(minLength: 0)
            transportButton(isPlaying ? "pause.fill" : "play.fill", size: playIcon) {
                playOverride = !isPlaying
                music.togglePlayPause()
            }
            Spacer(minLength: 0)
            transportButton("forward.fill", size: sideIcon) { music.next() }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28)
    }

    private func transportButton(_ system: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: size, weight: .regular))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 볼륨 (로컬 직접 제어)

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").font(.footnote).foregroundStyle(.white.opacity(0.5))
            AccentSlider(value: $volume, accent: .white) { editing in
                draggingVolume = editing
                if editing { Haptics.light() }
                if !editing { app.volume.setVolume(volume) }
            }
            Image(systemName: "speaker.wave.3.fill").font(.footnote).foregroundStyle(.white.opacity(0.5))
        }
    }

    // MARK: - 하단: 가사 / 출력 / 역할

    private var bottomRow: some View {
        HStack {
            Spacer()
            Button { showLyrics = true } label: { Image(systemName: "quote.bubble").font(.system(size: 20)) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
            Spacer()
            outputButton
            Spacer()
            Button { showDetail = true } label: { Image(systemName: "list.bullet").font(.system(size: 20)) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
            Spacer()
        }
        .padding(.top, 2)
    }

    /// 출력 — 이 아이패드 Music → USB DAC (SACD 30n). 리모컨 연결 상태/역할 관리.
    private var outputButton: some View {
        Menu {
            Text("출력: 이 아이패드 Music → USB DAC (Marantz SACD 30n)")
            ForEach(app.nowPlaying?.outputLines ?? [], id: \.self) { Text($0) }
            if net.isConnected, !net.connectedPeerNames.isEmpty {
                Text("리모컨 연결: \(net.connectedPeerNames.joined(separator: ", "))")
            } else {
                Text("리모컨(아이폰) 연결 대기 중")
            }
            Divider()
            Button { showDiag = true } label: { Label("연결 진단", systemImage: "stethoscope") }
            Button { net.rescan() } label: { Label("다시 검색", systemImage: "arrow.clockwise") }
            Button(role: .destructive) { app.resetRole() } label: { Label("역할 변경", systemImage: "arrow.left.arrow.right") }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "hifispeaker.2.fill").font(.system(size: 20))
                Text(app.nowPlaying?.output?.rateText ?? "SACD 30n").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(app.themeAccent)
        }
    }

    private var disconnectedBanner: some View {
        HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
            Text(net.statusDetail).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            Spacer(minLength: 0)
            Button { net.rescan() } label: { Image(systemName: "arrow.clockwise") }.font(.caption)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.1), in: Capsule())
    }
}
