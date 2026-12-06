import AVFoundation
import Foundation

/// 백그라운드 유지 — 무음 오디오를 다른 앱과 섞어(mixWithOthers) 반복 재생해 iOS 가 앱을 멈추지 않게 한다.
/// 리모컨(아이폰)은 소리 경로가 아니라 켜 두어도 안전하다. 플레이어(아이패드)는 이 앱의 오디오 세션이 DAC 샘플레이트를
/// 바꿀 수 있어 기본 꺼짐 — 아이패드는 화면 분할(두 앱 모두 foreground)이 가장 안정적이다.
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()
    private static let key = "backgroundKeepAlive.v1"

    private var player: AVAudioPlayer?

    /// 사용자가 정한 값. 없으면 nil(= 역할별 기본값).
    static var stored: Bool? {
        UserDefaults.standard.object(forKey: key) as? Bool
    }

    static func isEnabled(isRemote: Bool) -> Bool {
        stored ?? isRemote
    }

    static func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: key)
    }

    /// 리모컨이 외장하드(FWPlayer) 재생을 시작하면 true. 무음 오디오 세션이 켜져 있으면 아이패드 출력 샘플레이트가 44.1 kHz 에
    /// 묶여 FWPlayer 가 하이레조(96/192 kHz)를 못 내므로, 그동안은 사용자가 켜 두었어도 쉰다. 앱을 다시 켜면 false 로 돌아온다(메모리에만 둠).
    static var suspended = false
    /// 같은 기기의 FWPlayer 가 곡을 불러오거나 재생하는 중이면 true(아이패드에서 FWPlayer 를 직접 눌렀을 때도 쉬도록).
    /// 아이폰의 명령(`suspended`)과 별개로, 둘 중 하나라도 true 면 무음 오디오를 쉰다.
    static var fileBusy = false

    func apply(enabled: Bool) {
        (enabled && !Self.suspended && !Self.fileBusy) ? start() : stop()
    }

    private func start() {
        guard player == nil else { if player?.isPlaying == false { player?.play() }; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: Self.silentWAV())
            p.numberOfLoops = -1
            p.volume = 0
            p.prepareToPlay()
            p.play()
            player = p
        } catch {
            AppLog.shared.add("백그라운드", "유지 시작 실패: \(error.localizedDescription)")
        }
    }

    private func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 1초짜리 무음 16-bit 모노 8kHz WAV
    private static func silentWAV() -> Data {
        let rate: UInt32 = 8000
        let samples = Int(rate)
        let dataSize = UInt32(samples * 2)
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + dataSize)
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16)
        u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }
}
