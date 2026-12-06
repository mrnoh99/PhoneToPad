import SwiftUI

@main
struct AppleMusicRemoteApp: App {
    // @StateObject 로 두면 App 이 AppModel 의 모든 @Published 변경(재생 위치 등)마다 다시 그려진다.
    // 객체는 한 번만 만들고, 화면 쪽만 environmentObject 로 관찰한다.
    private let app = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var backgroundedAt: Date?
    /// 백그라운드에서는 화면을 비워 SwiftUI 갱신(CPU)을 0으로 만든다. 재생·연결은 그대로 둔다.
    /// (백그라운드 CPU 80%/60초 초과 시 iOS 가 앱을 종료한다)
    @State private var uiVisible = true

    var body: some Scene {
        WindowGroup {
            Group {
                if uiVisible {
                    ContentView()
                        .environmentObject(app)
                } else {
                    Color.black.ignoresSafeArea()
                }
            }
            // 앱이 다시 활성화되면(백그라운드/잠금 복귀) 끊긴 연결을 재시도한다.
            .onChange(of: scenePhase) { _, phase in
                let keep = BackgroundKeepAlive.isEnabled(isRemote: app.role == .remote) && app.role != .unset
                if phase == .background {
                    backgroundedAt = Date()
                    uiVisible = false
                }
                if phase == .active {
                    uiVisible = true
                    let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
                    backgroundedAt = nil
                    BackgroundKeepAlive.shared.apply(enabled: keep)
                    app.onBecomeActive(awayFor: away)
                }
                // 백그라운드 유지가 켜져 있으면 FWPlayer 연결을 끊지 않는다
                if phase == .background, app.role == .remote, !keep { app.fw.appDidEnterBackground() }
            }
        }
    }
}
