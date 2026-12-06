# FWPlayer 쪽 변경 요청 (PhoneToPad 연동용)

> 상태: 구현 완료(FWPlayer PR #61 머지). 내용은 HANDOFF.md 14번 참고.

대상 저장소: `mrnoh99/FWPlayer`. PhoneToPad 세션에는 이 저장소 push 권한이 없어 문서로 넘긴다.

## 1. 대기 중에도 background 에서 연결을 받을 것 (우선순위 높음)
- 증상: FWPlayer 가 background(재생 전/정지)이면 PhoneToPad 가 찾지 못한다. FWPlayer 를 앞으로 가져오면 바로 연결된다.
- 원인(추정, 미검증): iOS 가 재생 중이 아닌 background 앱을 멈춰 Bonjour 광고(`_fwplayer._tcp`)와 TCP 수락이 중단된다.
- 제안: 설정 스위치 "백그라운드 유지"(기본 꺼짐)를 추가한다. 켜면 무음 오디오를 반복 재생해 앱이 멈추지 않게 한다.
  - `UIBackgroundModes` 에 `audio` 가 이미 있는지 확인(재생용으로 있을 가능성이 큼).
  - 무음 재생은 `AVAudioPlayer` 로 볼륨 0 의 짧은 WAV 를 `numberOfLoops = -1`.
  - 주의: 무음 재생이 DAC 샘플레이트를 바꿀 수 있다. 실제 곡 재생 중에는 무음 플레이어를 멈추고, 곡 재생이 끝나면 다시 시작한다. 곡의 DoP/고해상도 경로와 같은 세션을 쓰므로 세션 category·mixWithOthers 설정이 곡 재생과 충돌하지 않는지 확인한다.
- 참고 구현: PhoneToPad `AppleMusicRemote/BackgroundKeepAlive.swift` (`.playback` + `.mixWithOthers`, 8 kHz 모노 무음 WAV 반복).

## 2. 확인 방법
1. FWPlayer 를 켜고 다른 앱으로 전환 → PhoneToPad 에서 "다시 찾기".
2. 스위치 끔: 찾지 못함(현재 증상). 스위치 켬: 바로 찾아 연결.
3. 곡 재생 시작 시 DAC 샘플레이트가 곡 값 그대로인지(SACD 화면) 확인.

## 3. 그 외(선택)
- PhoneToPad 는 Apple Music 재생 중 샘플레이트 숫자를 표시하지 않는다(build 103). 파일 재생은 FWPlayer 의 `audioFormat` 문자열을 그대로 표시하므로, 필요하면 실제 출력 샘플레이트 필드를 프로토콜에 추가하면 PhoneToPad 가 더 정확히 표시할 수 있다(프로토콜 버전 올림 필요).
