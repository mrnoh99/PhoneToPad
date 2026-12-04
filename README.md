# PhoneToPad

아이폰으로 **아이패드에서 재생 중인 Apple Music** 을 원격 조종하는 개인용 앱.
Apple Music 앱과 비슷한 화면(홈 · 새로운 음악 · 보관함 · 검색 · 리모콘)으로 **재생 · 곡 선택 · 대기열 · 볼륨**을
조작하고, 현재 곡 정보(제목/아티스트/앨범아트/가사/음질)를 보여줍니다.
소리는 **아이패드 Music → USB DAC → Marantz SACD 30n** 으로 나갑니다(AirPlay 가 아님).

> 근거리(같은 WiFi 권장) 환경 가정. (예: 아이패드 Pro 10.5 / iPadOS 17.7, 아이폰 / iOS 26.5)
> 연결 자체에는 같은 Apple ID 가 **필요 없습니다**(같은 Apple ID 는 Apple Music 콘텐츠 공유용).

## 동작 원리

iOS 에는 "다른 기기의 Music 앱을 네트워크로 원격 조종" 하는 공개 API가 **없습니다.**
그래서 **하나의 유니버설 앱**을 두 기기에 모두 설치하고 역할만 나눕니다.

| 기기 | 역할 | 하는 일 |
|------|------|---------|
| **아이패드** | 플레이어 / 중계 | 받은 명령을 `MPMusicPlayerController.systemMusicPlayer` 로 **실제 Music 앱**에 전달 + 곡 정보·라이브러리 목록 전송 |
| **아이폰** | 리모컨 | 화면 조작을 명령으로 전송 + 곡 정보·목록 표시 |
| (선택) **Mac** | 플레이어 | Mac Catalyst 빌드. Music 앱의 곡 정보를 AppleScript 로 읽음(자동화 권한 필요) |

- **두 기기 연결**: 같은 LAN 이면 **Network.framework 직접 TCP 연결**(Bonjour 탐색 + PIN 파생키 AES-GCM 암호화, 지연 낮음)을
  우선 쓰고, 안 되면 **MultipeerConnectivity**(근거리 자동 검색·연결)로 자동 폴백합니다. 외부 서버는 필요 없습니다.
- 외부 라이브러리 의존성은 Marantz SACD 30n 리모컨 패키지(`SACD30nKit`) 하나뿐이며, 나머지는 전부 Apple 프레임워크
  (SwiftUI / MultipeerConnectivity / Network / MediaPlayer / MusicKit / AVFoundation / CryptoKit)입니다.

## 화면 구성

### 아이폰 (리모컨)
하단 탭 5개 + 미니플레이어. 미니플레이어를 누르면 **Now Playing** 전체 화면이 올라옵니다.

- **홈 / 새로운 음악 / 검색**: Apple Music 카탈로그(**MusicKit**) 기반. 홈은 추천, 새로운 음악은 차트.
  항목을 누르면 아이패드에서 재생합니다. (MusicKit 권한·App ID 설정 필요 — 아래 빌드 참고)
  홈·새로운 음악 우측 상단 안테나 메뉴에 **연결 상태 · 다시 검색 · 역할 변경 · 연결 진단**이 있습니다.
- **보관함**: 아이패드(플레이어)의 음악 라이브러리를 받아와 표시합니다(아이패드에 미디어 라이브러리 권한 필요).
  - **플레이리스트**: Apple Music 의 **폴더(트리) 구조 그대로**. 폴더 썸네일은 안에 든 플레이리스트의 앨범아트 모자이크.
    "현재 재생 중인 플레이리스트" 버튼으로 지금 재생 중인(없으면 가장 최근에 연) 플레이리스트를 바로 엽니다.
  - **앨범 / 아티스트 / 곡**: 보관함 전체 목록(검색 지원). 앨범은 수록곡, 아티스트는 그 아티스트의 곡으로 이동하고,
    곡 탭은 탭한 곡부터 전체 곡 순서로 재생합니다. 곡이 많으면 오른쪽 **가나다/ABC 색인**과 **현재 곡으로 이동** 버튼이 나옵니다.
    앨범 탭의 "현재 재생 중인 앨범" 버튼은 지금 곡의 앨범 목차를 엽니다(스트리밍 곡은 카탈로그에서 목차를 받아 재생).
  - **곡 ⋯ 메뉴**: 다음에 재생 / 맨 뒤에 재생 / 플레이리스트에 추가 / 앨범으로 이동.
  - **순서 편집**: 플레이리스트·앨범·아티스트 상세의 ⋯ 메뉴에서 곡을 끌어 순서를 바꿉니다.
    **이 앱 안에만 저장되고 재생 순서에 반영될 뿐, Music 앱 자체의 순서는 바뀌지 않습니다**(공개 API 없음).
  - **재생 대기열 화면**(상세 화면 우측 상단 ≡): 반복 · 셔플 토글과 앞으로 재생될 곡.
    **이 앱이 시작한 재생과 "다음에 재생"으로 추가한 곡만** 정확히 보입니다(시스템 큐는 읽을 수 없음).
    Music 앱에서 직접 다른 곡을 재생하면 기록은 자동으로 비워집니다.
  - 썸네일은 화면에 보일 때만 요청하고(지연 로딩), 목록·썸네일은 디스크에 캐시해 오프라인에서도 마지막 상태를 보여줍니다.
- **리모콘**: Marantz SACD 30n 리모컨(`SACD30nKit`).
- **Now Playing**: 앨범아트 · 진행바(탭/드래그로 이동) · 이전/재생/다음 · 볼륨(드래그 중에도 실시간 반영) · 반복/셔플 ·
  제공 음질 · 상세 정보 · **가사**(곡 내장 가사 → 없으면 LRCLIB, 시간 정보가 있으면 현재 줄 강조/탭 이동) · 아이패드 출력 정보.
  재생/일시정지·반복·셔플은 응답을 기다리지 않고 화면부터 바뀌며, 연결이 끊기면 알려 줍니다.
  재생 앱이 **Classical** 이면 화면 테마가 마룬 색으로 바뀌고 "Classical" 워드마크가 표시됩니다.

### 아이패드 (플레이어)
iPad Music 앱과 같은 Now Playing 화면(가로면 2단). 컨트롤은 로컬에서 직접 `systemMusicPlayer` 를 제어하고,
재생 앱(**Music / Classical**)을 고를 수 있으며, 앞으로 재생될 "다음 곡"이 한 줄로 표시됩니다.
출력 버튼에는 아이패드가 읽은 **실제 출력 포트와 샘플레이트**(예: USB DAC · 48 kHz)가 나옵니다.
단, 샘플레이트는 이 앱 오디오 세션 기준 참고값이라 DAC 가 곡마다 실제로 받는 포맷과 다를 수 있습니다.

### 폴더 구조에 대한 주의
폴더 구조는 공개 API 가 없어 `MPMediaPlaylist` 의 비공개 속성(`isFolder`, `parentPersistentID`)을 읽습니다.
OS 업데이트로 읽히지 않으면 폴더 없이 평평한 목록으로 표시됩니다.

## 연결 경로 & 페어링

- **LAN 직접 연결(우선)**: 아이패드가 Bonjour(`_phonetopad._tcp`)로 광고하고 아이폰이 같은 PIN 의 상대를 찾아 TCP 로 접속합니다.
  모든 프레임은 PIN 에서 파생한 키로 AES-GCM 암호화·인증되며, PIN 이 다르면 복호화에 실패해 즉시 끊깁니다.
  P2P(AWDL)는 쓰지 않아 지연 변동이 작습니다. 끊기면 리모컨이 자동으로 다시 탐색·접속합니다.
- **Multipeer(폴백)**: LAN 직접 연결이 안 되면(공유기 AP 격리, 로컬 네트워크 권한 거부 등) **인프라 WiFi + P2P WiFi(AWDL) + Bluetooth** 를
  자동 병행해 연결합니다. 세션은 `.required` 암호화입니다. 앨범아트 전송 때문에 WiFi 가 사실상 필수입니다.
- **페어링 코드(PIN)**: 역할 선택 화면에서 두 기기에 **같은 코드**를 입력하면 그 둘끼리만 연결됩니다.
  - ⚠️ **비워 두면 고정된 기본 키로 연결**되어 같은 네트워크의 같은 앱은 누구나 접속할 수 있습니다. **코드를 지정하세요.**
  - ⚠️ 광고에는 PIN 의 해시에서 만든 식별자가 실리므로, **짧은 숫자 PIN 은 추측될 수 있습니다.** 길고 임의의 코드를 권합니다.
    (개인 LAN 용 수준의 보호이며, 이 부분의 강화는 개선 과제입니다.)
- **역할 페어링**: `player ↔ remote` 처럼 역할이 보완될 때만 연결(둘 다 같은 역할이면 무시).
- **자동 재연결**: 끊기면 재탐색·재연결하고, 앱이 다시 활성화될 때도 재시도합니다. LAN 탐색기가 죽는 경우(백그라운드 복귀 등)에 대비해
  접속 전까지 주기적으로 탐색기를 새로 시작합니다.
- **전송 최적화**: 진행 위치·볼륨 중간값은 유실돼도 되는 작은 패킷으로(`unreliable`), 곡 정보에서는 앨범아트를 빼고 해시만 보내
  리모컨에 없을 때만 따로 받습니다(작은 명령이 큰 패킷에 막히지 않도록).

### 연결 진단
안테나 메뉴(또는 재생 화면 출력 버튼 메뉴)의 **연결 진단**에서 다음을 볼 수 있습니다.
사용 중인 경로(LAN/Multipeer) · 지연(ms) · LAN 상태(PIN 불일치/로컬 네트워크 권한 거부 구분) · 두 기기의 앱 빌드 비교 ·
Mac 자동화 권한 상태 · 최근 로그(복사 가능) · 리모컨에서 아이패드 로그 가져오기. 이상 동작을 보고할 때 로그를 함께 주시면 원인 파악이 빨라집니다.

## 구성 파일

```
project.yml                       # XcodeGen 스펙 (빌드 번호·설정의 원본)
.github/workflows/build.yml       # CI: 로직 테스트 + iOS 시뮬레이터/Mac Catalyst 빌드
LogicTests/                       # 순수 로직 단위 테스트(SwiftPM) — 앱 소스를 심볼릭 링크로 가리킴
AppleMusicRemote/
  Info.plist                      # 권한 설명 + Bonjour 서비스
  AppleMusicRemoteApp.swift       # @main
  AppModel.swift                  # 전역 상태 + 네트워크/음악/볼륨 연결
  AppModel+Remote.swift           # 리모컨 보조: 연결 확인·낙관적 갱신·추가 명령·ack·토스트·내 순서
  ContentView.swift               # 역할 선택(+페어링 코드 입력) + 곡 카드(공용)
  PlayerView.swift                # 아이패드 플레이어 화면
  RemoteControlView.swift         # 리모컨 Now Playing(전체화면 풀 UI)
  AppleMusicHomeView.swift        # 홈 / 새로운 음악 / 검색 (MusicKit)
  MusicLibraryView.swift          # 리모컨 탭 구성 · 미니플레이어 · 보관함(플레이리스트/현재 앨범/목록)
  LibraryBrowseViews.swift        # 보관함 앨범·아티스트·곡 목록
  LibraryQueueViews.swift         # 재생 대기열 · 곡 ⋯ 메뉴 · 플레이리스트 선택
  LibraryComponents.swift         # 공용 구성 요소(로딩 상태·행·썸네일·색인 바·다음 곡)
  MusicLibraryProvider.swift      # 플레이어 측 MPMediaQuery 목록 생성 + 큐 재생/추가
  ThumbStore.swift                # 썸네일 지연 로딩 + 디스크 캐시
  DiagnosticsView.swift           # 연결 진단 화면
  AppLog.swift                    # 앱 안 진단 로그
  LyricsService.swift / LyricsView.swift   # 가사 조회(곡 내장 → LRCLIB) + 가사 창
  CatalogArtwork.swift            # MusicKit → iTunes 카탈로그 정보·앨범아트 조회
  BoundedCache.swift              # 개수 제한(LRU) 캐시
  Messages.swift                  # Codable 명령 / 곡정보 / 목록 패킷
  MultipeerService.swift          # 송수신 허브: LAN 우선 → Multipeer 폴백, 지연·트래픽 측정
  LANTransport.swift              # Network.framework TCP + Bonjour + 인증/재접속
  LANFrameCodec.swift             # LAN 프레임 AES-GCM 부호화(순수 로직)
  QueueLogic.swift / OrderLogic.swift / IndexLogic.swift   # 대기열·내 순서·색인 규칙(순수 로직)
  MusicController.swift           # systemMusicPlayer 제어 + 곡정보 관찰
  VolumeController.swift          # MPVolumeView 볼륨 조작
  SystemMediaRemote.swift, MacNowPlaying*  # Mac(Catalyst) 플레이어용 곡 정보 조회
```

## 빌드 & 설치

1. **클론 후 바로 Xcode 로 열기** — 별도 생성 단계 없이 그대로 열립니다.
   ```sh
   git clone https://github.com/mrnoh99/PhoneToPad.git
   cd PhoneToPad
   open PhoneToPad.xcodeproj      # Xcode 16+ (권장: Xcode 26.x)
   ```
   > `PhoneToPad.xcodeproj` 는 저장소에 포함돼 있습니다. 소스 폴더(`AppleMusicRemote`)는
   > **파일시스템 동기화 그룹**이라, 파일을 추가/삭제해도 Xcode 가 자동 반영합니다.
   > (Xcode 16 이상 필요 — 동기화 그룹 기능)

   <details><summary>대안: XcodeGen 으로 재생성</summary>

   ```sh
   brew install xcodegen
   xcodegen generate             # project.yml → PhoneToPad.xcodeproj 재생성
   ```
   `project.yml` 이 빌드 설정의 원본입니다. 설정을 바꿀 땐 `project.yml` 을 고치고
   재생성하는 것을 권장합니다(그래야 커밋된 .xcodeproj 와 어긋나지 않습니다).
   </details>

2. **서명**: 타겟 → Signing & Capabilities 에서 본인 Apple ID 팀 선택
   (무료 계정 = 7일마다 재설치 / 유료 계정 = 1년). 기본 팀 ID 가 박혀 있으니 본인 팀으로 바꾸세요.
   - 빌드엔 **iOS 26 SDK 지원 Xcode(=Xcode 26.x)** 필요(아이폰 26.5 설치용).
   - Deployment Target 은 **iOS 17.0** (아이패드 17.7 도 설치 가능).
   - **MusicKit**: 홈 · 새로운 음악 · 검색과 스트리밍 앨범아트·음질 정보에 필요합니다.
     개발자 포털 App ID → App Services 에서 MusicKit 을 체크하세요(유료 개발자 계정 필요). 없으면 해당 화면은 비어 보이고
     앨범아트·상세 정보는 iTunes 검색(인증 불필요)으로 대체됩니다.
3. **두 기기 모두**에 같은 앱을 설치하고 **같은 WiFi** 에 두세요(Bluetooth ON 권장). **빌드 번호도 같게** 맞추세요
   (다르면 진단 화면과 보관함 목록에 경고가 표시됩니다).
4. **권한**: 설치 후 "로컬 네트워크" · (아이패드) "미디어 및 Apple Music" 을 허용하세요.
   로컬 네트워크를 거부하면 LAN 직접 연결은 안 되고 Multipeer 로 폴백합니다.
   Mac 플레이어는 시스템 설정 › 개인정보 보호 및 보안 › **자동화** 에서 PhoneToPad › Music 을 켜야 앨범아트를 읽습니다.

### 테스트 & CI
- 순수 로직(프로토콜 직렬화·하위 호환, LAN 프레임 암복호화·PIN 불일치 거부, 내 순서, 대기열 규칙, 색인)은 `LogicTests` 에 단위 테스트가 있습니다.
  macOS 에서 `swift test --package-path LogicTests` 로 실행합니다.
- GitHub Actions(`.github/workflows/build.yml`)가 푸시마다 **로직 테스트 + iOS 시뮬레이터 빌드 + Mac Catalyst 빌드**를 돌립니다
  (같은 브랜치의 이전 실행은 자동 취소). CI 는 컴파일과 단위 테스트만 확인하며, **실기기 동작은 검증하지 않습니다.**

## 사용법

1. **페어링 코드**: 두 기기의 역할 선택 화면에서 **같은 코드**를 입력하세요(예: 임의의 긴 문자열). 비워 두면 보호되지 않습니다.
2. **아이패드**: 재생 앱(**Music / Classical**)을 고르고 **"이 기기에서 음악 재생"** 선택
   → 미디어 라이브러리·로컬 네트워크 권한 **허용** → 해당 앱에서 재생 시작.
   (안정적인 동시 사용은 아래 **Slide Over 권장** 참고.)
3. **아이폰**: **"리모컨으로 사용 (아이폰)"** 선택.
4. 자동 연결되면 아이폰에 곡 정보가 뜨고 재생 · 곡 선택 · 볼륨이 동작합니다.
   연결이 끊겨도 자동으로 다시 연결을 시도하며, 끊긴 동안에는 미니플레이어가 흐려지고 조작 시 알림이 표시됩니다.
   안 붙으면 **연결 진단** 을 열어 경로·LAN 상태·빌드 일치 여부를 확인하세요.

## 아이패드 연결 유지 — Slide Over 권장 ✅

아이패드에서 Music/Classical 앱과 **함께** 쓰면서 연결을 끊기지 않게 하려면
**Split View 가 아니라 Slide Over** 로 PhoneToPad 를 띄우세요.

| 방식 | 동작 | 연결 유지 |
|------|------|-----------|
| **Slide Over** (권장) | PhoneToPad 를 **떠 있는 패널**로, Music 은 뒤 전체화면 | ✅ 잘 유지됨 |
| Split View | 두 앱을 나란히 분할 | ⚠️ Music 을 만지면 끊길 수 있음 |

**왜 그런가** — iOS 는 화면 자동 잠금 해제(`isIdleTimerDisabled`)를 **그 순간 활성(`foregroundActive`)인 앱**의 설정만 적용합니다.
- **Split View**: Music 을 터치하는 순간 PhoneToPad 가 `foregroundInactive` 가 되어 "자동 잠금 끄기"가 무시됨 → 시간이 지나면 화면이 꺼지고 앱이 백그라운드로 가 연결이 끊깁니다.
- **Slide Over**: PhoneToPad 패널이 앞에 떠 있는 동안 **계속 활성**으로 유지되어 자동 잠금이 차단됨 → 앱이 살아있고 연결도 유지됩니다. 뒤의 Music 은 `systemMusicPlayer` 라 비활성이어도 재생이 계속됩니다.

> 주의: Slide Over 패널을 **화면 밖으로 밀어 숨기면** PhoneToPad 가 백그라운드로 가 끊깁니다. 패널은 보이게 두세요.

## 알려진 한계

- **아이패드 앱은 포그라운드(활성)로 켜 두세요.** iOS 백그라운드 제약으로 앱이 백그라운드로 가면
  잠시 뒤 연결/명령 수신이 끊길 수 있습니다. 이 앱은 소리를 직접 내지 않아 오디오 백그라운드 모드를 쓸 수 없습니다.
  플레이어 화면은 자동 잠금을 끄고(끊겨도 자동 재연결), 위 **Slide Over 권장** 방식을 쓰면 가장 안정적입니다.
- **시스템 재생 큐는 읽을 수 없습니다.** 대기열 화면과 "다음 곡"은 이 앱이 시작/추가한 재생에 한해 정확합니다.
- **라이브러리·플레이리스트의 곡 순서를 영구히 바꾸는 공개 API 가 없습니다.** '순서 편집'은 이 앱 안에서만 유효합니다.
- **가사**: Apple Music 자체(싱크) 가사는 공개 API 가 없어 사용할 수 없습니다. 곡 내장 가사 또는 LRCLIB 를 씁니다.
- **볼륨 조절**은 공식 API 가 없어 `MPVolumeView` 내부 슬라이더를 조작하는 비공식 기법을 씁니다.
  개인용/사이드로드에선 동작하지만 향후 OS 업데이트로 깨질 수 있습니다(재생·다음·이전 버튼은 영향 없음).
- 하드웨어 볼륨 버튼으로 바꾼 값은 리모컨에 즉시 반영되지 않을 수 있습니다(다음 곡정보 갱신 시 동기화).
- **샘플레이트 표시는 참고값**입니다(곡별 실제 DAC 입력 포맷은 공개 API 로 알 수 없음).
- 공유기의 **AP/클라이언트 격리**가 켜져 있으면 LAN 직접 연결이 안 되고 Multipeer 로 폴백합니다.

## 비고

개인용 앱이라 App Store 심사 대상이 아닙니다. 현재 곡 정보를 읽는 `SystemMediaRemote.swift` 가 **비공개 API(MediaRemote)** 를 쓰고,
`systemMusicPlayer` 원격 조종 컨셉과 폴더 구조 속성(비공개)도 심사에서 거절될 수 있습니다. 배포용으로 바꾸려면 이들을 제거하고
개인정보 매니페스트(`PrivacyInfo.xcprivacy`)를 추가해야 합니다.

---

<sub>Developed by JaiSung NOH MD., 2026 · 버전/빌드 번호는 `project.yml` 참고</sub>
