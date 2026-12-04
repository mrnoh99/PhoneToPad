import UIKit

/// 가벼운 촉각 피드백 (Mac Catalyst 에서는 아무 일도 일어나지 않는다)
enum Haptics {
    /// 재생·다음·이전·반복·셔플·볼륨 확정 같은 조작
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    /// 대기열/플레이리스트 추가 성공
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}
