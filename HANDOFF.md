# PhoneToPad 인수인계 문서

다른 에이전트가 이 프로젝트를 이어받을 수 있도록 지금까지의 작업을 정리한 문서입니다.
작성 시점: build **102** (CI 결과는 아래 9장 참고). 최근 작업은 **9장(외장하드 파일 재생 연동)** 에 있습니다. 사용자는 **한국어**로 대화합니다.

> 이 문서의 "기기에서 확인됨"은 **사용자가 직접 써 보고 동작한다고 말한 것**만 뜻합니다.
> "CI 통과"는 컴파일과 단위 테스트까지만 확인된 것이고, 화면·재생이 실제로 맞는지는 별개입니다.

---

## 1. 앱이 하는 일

- **아이폰 = 리모컨, 아이패드 = 플레이어.** 아이패드의 `systemMusicPlayer`(Music 앱 재생)를 아이폰이 원격 조종합니다.
- 소리 경로: 아이패드 → USB DAC → Marantz SACD 30n (AirPlay 아님).
- 연결: 같은 와이파이면 **Network.framework(TCP + Bonjour `_phonetopad._tcp`)** 직접 연결, 아니면 **MultipeerConnectivity** 로 대체. PIN 에서 만든 키로 AES-GCM 암호화.
- 사용자는 가정에서만 쓰므로 보안은 "같은 PIN 이면 충분"이라고 명시했습니다.
- 저장소: `mrnoh99/PhoneToPad`, 작업 브랜치 `main` (직접 커밋·푸시). 지금까지 커밋 150개 이상.

## 2. 작업 규칙 (사용자와 합의된 흐름)

1. **변경마다 빌드 번호를 올립니다.** `project.yml` 의 `CURRENT_PROJECT_VERSION` 한 줄과 `PhoneToPad.xcodeproj/project.pbxproj` 의 `CURRENT_PROJECT_VERSION = N;` 두 줄을 같이 바꿉니다. (문서만 바꾸는 커밋은 올리지 않아도 됩니다.)
2. 커밋 → `git push origin main`(실패 시 재시도). **PR 은 사용자가 요청할 때만** 만듭니다.
3. **CI 결과를 확인해서 보고합니다.** 푸시 직후 몇 분은 check-run 이 비어 있을 수 있으니 반복 조회하세요.
   - `gh api repos/mrnoh99/PhoneToPad/commits/<sha>/check-runs --jq '[.check_runs[] | "\(.name): \(.status) \(.conclusion)"] | join(" | ")'`
   - 세 항목: `Logic tests`, `Build (iOS Simulator)`, `Build (Mac Catalyst)`.
   - **새 푸시가 오면 이전 CI 가 취소됩니다**(concurrency). 이전 빌드의 코드가 새 빌드에 모두 들어 있으면 문제 없습니다.
4. 샌드박스에는 **Xcode/swift 가 없어** 컴파일을 로컬에서 못 합니다. 컴파일은 CI 로만 확인되므로, 중괄호·괄호 균형은 스크립트로 확인하고 시그니처를 신중히 다루세요.
5. GitHub 는 **`gh api` REST 만** 사용합니다(GraphQL 이 필요한 `gh pr` 등은 막혀 있음, GitHub MCP 도구는 폐기됨).
6. 답변 방식: 한국어, 결과를 **솔직하게**. "CI 통과"와 "기기에서 확인됨"을 구분하고, 확인 못 한 것은 그렇게 말합니다. 사용자는 설치 후 직접 써 보고 스크린샷/로그를 보냅니다.
7. 사용자가 붙여 주는 **진단 로그**(연결 진단 화면의 `AppLog`)와 스크린샷이 버그 단서의 대부분입니다. 아이패드 쪽 로그는 연결 진단 → "상대 기기(아이패드) 로그 가져오기"로 리모컨에서 볼 수 있습니다.
8. **다른 저장소(FWPlayer, FWPlayerRemote, SACD30N)는 읽기만 가능**합니다. `add_repo`(access: read)로 공개 저장소를 shallow clone 해서 `/home/user/mrnoh99/<이름>` 에 두고 읽습니다(clone 전에 `find . -maxdepth 1 -name '*:*'` 확인, `GIT_LFS_SKIP_SMUDGE=1`). 이 세션에서 그 저장소로 **push 할 수 없고**, 고치려면 `add_repo` 를 access: push 로 다시 요청해야 하며 거절될 수 있습니다.
9. 저장소에 모델 이름 같은 식별자를 쓰지 않습니다. 커밋 트레일러는 하네스가 알려 주는 규칙을 따르세요.

## 3. 저장소 구성

```
AppleMusicRemote/          앱 소스(37개 Swift 파일, 약 1만 1천 줄) — 폴더 동기화라 새 파일은 자동 포함됨
LogicTests/                SwiftPM 패키지: 순수 로직 단위 테스트 (소스는 앱 폴더로의 심볼릭 링크)
PhoneToPad.xcodeproj       project.yml 에서 만든 것을 직접 수정해 쓰는 중(CI 는 xcodegen 을 돌리지 않음)
.github/workflows/build.yml  logic-tests + iOS 시뮬레이터 + Mac Catalyst 빌드
README.md                  사용자용 설명(전면 개정됨, 최신 기능 일부는 미반영일 수 있음)
```

**순수 로직 파일**(화면 없이 테스트 가능, `LogicTests/Sources/PhoneToPadLogic/` 에 심볼릭 링크):
`Messages`, `LANFrameCodec`, `OrderLogic`, `QueueLogic`, `IndexLogic`, `AlbumLogic`, `FavoriteLogic`, `QueueHistoryStore`.
새 순수 로직 파일을 만들면 `ln -s ../../../AppleMusicRemote/<파일>.swift` 로 링크를 추가해야 테스트에 들어갑니다. 테스트는 `LogicTests/Tests/PhoneToPadLogicTests/` (약 70개).

**핵심 파일**
| 파일 | 역할 |
|---|---|
| `Messages.swift` | 프로토콜 전체(Packet, RemoteCommand, 요청·응답 구조체). **선택 필드로만 확장**해 예전 빌드와 호환 |
| `MultipeerService.swift`, `LANTransport.swift` | 연결 허브, LAN 직접 연결, 핑/RTT |
| `AppModel.swift`, `AppModel+Remote.swift` | 앱 상태. 리모컨 쪽 동작(낙관적 UI, 즐겨찾기, 대기열 편집) |
| `MusicLibraryProvider.swift` | **아이패드 쪽**: 라이브러리 목록 생성, 재생, 대기열 관리, 플레이리스트 저장 |
| `MusicLibraryView.swift` | 보관함 화면, 곡 목록(`TrackList`), 앨범 상세, 전체 앨범 보기 |
| `LibraryQueueViews.swift` | 대기열 화면, 곡 메뉴(`TrackActions`/`TrackMenu`), 즐겨찾기 별, 플레이리스트 선택·저장 시트 |
| `AppleMusicHomeView.swift` | 홈·새로운 음악·검색(MusicKit) |
| `CatalogArtStore.swift` | 스트리밍 곡 앨범아트(곡 ID 로 MusicKit → iTunes 조회 순) |
| `FWProtocol.swift`, `FWLink.swift` | FWPlayer 원격 프로토콜(v13)과 길이 접두 JSON 연결. FWPlayer 원본에서 **타입 이름만 `FW` 접두사**로 바꿔 가져옴 |
| `FWPlayerClient.swift` | 아이패드 FWPlayer 찾기(Bonjour `_fwplayer._tcp`)·PIN 인증(키체인 `FWPINStore`)·상태 수신·명령 전송·자동 재연결 |
| `FWMapping.swift` | FWPlayer 상태 → `NowPlayingMessage`/`PlaybackPosition` 변환, 파일 목록 규칙, `PlaybackEngine`(순수 로직, 테스트 있음) |
| `AppModel+Files.swift` | 활성 엔진 전환·버튼 명령 라우팅·파일 재생/대기열 함수 |
| `FilesViews.swift` | 보관함 "외장하드(파일)" 화면(소스→폴더→곡), FWPlayer 플레이리스트, 파일 재생 대기열(`FilesQueueView`) |
| `QueueLogic.swift` | 대기열·재생한 곡·이전 곡·탭 재생 규칙(순수 로직) |
| `FavoriteService.swift` | MusicKit REST 로 즐겨찾기 추가 |
| `DiagnosticsView.swift`, `AppLog.swift` | 진단 화면·로그 |

## 4. 대기열 설계 (가장 많이 다듬은 부분)

Apple 의 `systemMusicPlayer` 는 **큐를 읽을 수 없고, 항목을 지우거나 옮길 수 없습니다**(`prepend`/`append`/`setQueue` 만 가능).
`perform(queueTransaction:)` 은 앱 전용 플레이어에만 있어 시스템 플레이어에서는 컴파일이 안 됩니다(빌드 72 에서 실패했던 이유).
그래서 아이패드가 **자기 대기열 기록(`managedQueue`)을 직접 들고** 있고, 리모컨은 그 사본(`appQueue`, `appQueueHistory`)을 받아 보여 줍니다.

- **항목 ID**: 보관함 곡은 `persistentID` 문자열, 스트리밍 곡은 `"store:<곡ID>"`. 지금 곡은 `itemID`(persistentID) 또는 `storeID` 로 찾습니다(`QueueLogic.Current.matches`).
- **편집(순서 변경·삭제·모두 지우기)**: 화면과 `managedQueue` 는 즉시 바꾸되, 시스템 큐는 **곡이 넘어가는 순간**(`applyPendingQueueEdit`)에 다시 만듭니다(재생 중 멈칫 방지). 이어질 곡이 없으면 그때 `player.stop()`.
- **재생한 곡(`history`)**: 곡이 바뀔 때 직전 곡을 쌓습니다(`noteNowPlaying`, 최대 300곡, `UserDefaults` 에 저장). 시스템 임시 제목("로드 중…", `PlaceholderTitle`)은 건너뜁니다.
- **이전 곡 버튼**(`AppModel.stepBack`): 3초 넘게 들었으면 처음부터, 아니면 `history` 의 가장 최근 곡으로 돌아가고 지금 곡과 기존 대기열이 뒤따릅니다.
- **곡 탭 재생**(`AppModel.playNow` → `PlayLibraryRequest.keepQueue`): 새 곡이 맨 앞, 듣던 곡(끝나지 않음)과 기존 대기열은 뒤로 밀립니다. **재생 중이면 항상 keepQueue 로 요청**하고 판단은 아이패드가 합니다(리모컨 사본이 비어 있을 수 있어서). 아이패드가 순서를 모르면 `insertAndSkip`(시스템 큐에 `prepend` 후 0.35초 뒤 `skipToNextItem`) — 이 지연은 임시방편입니다.
- **재생한 곡에서 '여기부터 재생'**: `playFromHistory(at:)` → `trimHistoryFrom`.
- **메뉴**(`TrackActions`): 지금 재생 / 여기부터 재생 / 다음에 재생 / 대기열에 추가 / 플레이리스트에 추가 / (위·아래로 이동, 제거) / 즐겨찾기에 추가 / 앨범으로 이동. `playNow`(지금 재생·행 탭)와 `fromHere`(여기부터 재생)는 화면마다 다릅니다.

## 5. 기기에서 확인된 것 / 아닌 것

**사용자가 동작한다고 말한 것**: 
LAN 직접 연결과 자동 복구, 보관함·플레이리스트·장르·작곡가 목록, 스와이프·길게 누르기 메뉴, 즐겨찾기 **추가**, 홈 최근 재생·지역 톱, 곡 메뉴 통일과 대기열 편집(순서·삭제·다음 곡 넘어감), "다음에 재생"이 지금 곡 바로 뒤에 들어가는 것(build 83), 대기열 화면 겹침 수정(build 94), 대기열의 스트리밍 곡 가수 정보와 앨범 전곡 재생.

**CI 만 통과했고 기기 확인 전**(최근 것부터):
- **build 100 외장하드(파일) 재생 연동**(9장). 연결·PIN·소스 목록·폴더 탐색·재생·재생 화면·엔진 전환·파일 대기열 전부 기기 확인 전
- build 99 홈·새로운 음악·검색의 **앨범 카드·노래 카드를 탭해도 대기열이 지워지지 않게** 한 것(사용자가 "대기열 리스트가 모두 사라진다"고 보고해 고침). 재생 중이면 앨범 곡들/그 곡을 `keepQueue` 로 맨 앞에 넣음
- build 98 재생한 곡에서 "여기부터 재생" (CI 세 항목 모두 통과)
- build 97 곡 탭 시 기존 대기열 유지(**사용자가 "사라졌다"고 보고해 고친 것** — 원인은 리모컨 대기열 사본이 비었을 때 덮어쓰는 경로로 빠진 것으로 추정)
- build 96 대기열을 플레이리스트로 저장(아이패드가 플레이리스트 생성을 허용하는지가 핵심)
- build 95 재생한 곡 저장, 대기열 흐름 테스트
- build 93 이전 곡 버튼으로 거슬러 가기, build 92 재생한 곡 목록·모두 지우기, build 91 탭 재생·전체 삭제
- build 90 홈 카드의 보관함 항목 그림(`ArtworkImage`), build 89 홈의 보관함 플레이리스트 재생(`playParameters.catalogId`)
- build 88 곡 전환 시 엉뚱한 자켓(Lorde) 수정, build 87 플레이리스트에만 있는 곡의 재생·추가
- build 85/86 홈·새로운 음악 맨 앞 재즈·클래식 차트(한국 저장소의 장르 이름이 다르면 안 나올 수 있음)
- build 84 스트리밍 곡 앨범아트

## 6. 알려진 한계 (Apple 제약 또는 미완)

- **즐겨찾기 해제는 불가능**: 평점 API 삭제는 HTTP 204 로 "성공"하지만 "좋아하는 음악"에 반영되지 않고, 즐겨찾기 DELETE 는 실패합니다. 별을 누르면 안내 토스트만 뜹니다. **추가**는 `POST /v1/me/favorites` 로 동작하며(평점 PUT 은 반영 안 됨), 이는 비공식 동작이라 Apple 이 바꾸면 깨질 수 있습니다.
- 곡 탭으로 다시 이어지는 **듣던 곡은 처음부터** 재생됩니다(위치 기억 안 함).
- 대기열 편집은 곡이 넘어갈 때 적용되고, 그 순간 넘어간 곡 첫 부분이 잠깐 들릴 수 있습니다.
- 같은 곡이 대기열에 여러 번 있으면 순서 변경이 ID 기준이라 같은 곡끼리는 의도와 다를 수 있습니다.
- 전체 앨범 보기(보관함에 없는 곡 포함) 행은 다른 목록과 완전히 같은 모양이 아닙니다(카탈로그 곡 정보에 길이가 없음).
- 앨범 상세에서 트랙 번호가 앨범아트로 바뀌었습니다(통일 요청). 번호가 필요하면 되돌릴 수 있습니다.
- 곡 이름 중복 제거 등 정책성 결정은 단순합니다. 같은 곡이 대기열에 두 번 있는 것은 정상으로 둡니다.
- **UI 테스트 없음**. 순수 로직만 단위 테스트합니다. 진짜 UI 테스트는 Xcode 테스트 대상 추가와 "가짜 재생 장치" 모드가 필요해서 보류했습니다.
- 큰 파일: `MusicLibraryView.swift`(약 1,290줄), `MusicLibraryProvider.swift`(약 1,300줄). 분리가 필요합니다.

## 7. 함정과 교훈 (같은 실수를 반복하지 마세요)

1. **`playbackStoreID` ≠ `persistentID`**. 보관함에 없는 스트리밍 곡은 persistentID 가 0 이거나 없고 `"store:"` 접두사 ID 를 씁니다. 지금 곡을 찾을 때 둘 다 확인해야 합니다(다음에 재생이 맨 뒤에 붙던 버그의 원인).
2. **MusicKit 보관함 항목 ID** 는 `i.`(곡)/`l.`(앨범)/`p.`(플레이리스트) 형태라 카탈로그 ID 가 아닙니다. 재생에는 `playParameters` 를 JSON 으로 인코딩해 `catalogId` 를 꺼내 씁니다(`AppleMusicHomeView.catalogID(of:)`).
3. **보관함 항목의 앨범아트 주소는 `https` 가 아닙니다**(`musickit://`). `AsyncImage` 로는 못 불러오므로 `ArtworkImage` 를 쓰거나 곡 ID 로 카탈로그 URL 을 받아 옵니다.
4. **플레이리스트에만 있는 곡**은 `MPMediaQuery.songs()` 로 찾을 수 없습니다. `resolveSong()` 이 목록으로 보낸 곡 기억(`knownItems`)과 `storeID` 로 대신합니다.
5. **시스템 임시 제목 "로드 중…"** 은 곡을 불러오는 동안 제목 자리에 들어옵니다. 이것으로 카탈로그를 검색하거나 앨범아트를 "제목|가수" 키로 고정하면 엉뚱한 앨범이 남습니다.
6. **SwiftUI**
   - `ForEach` 의 id 가 중복되면(같은 곡이 두 번) 행이 겹치고 둘 다 "재생 중"이 됩니다 → 행은 번호(offset)로 구분.
   - 끌기 상태는 `@GestureState` 로(제스처가 중간에 끊겨도 자동 복구).
   - `NavigationLink` 에 `TapGesture` 를 붙이면 선택이 막힙니다.
   - `app` 을 관찰하지 않는 Equatable 행에서는 상태를 안에서 읽으면 다시 그려지지 않습니다 → `on:`, `favoritesRevision` 처럼 값을 입력으로 넘깁니다.
   - 드래그 앤 드롭(`draggable`/`dropDestination`)은 목록 안에서 위·아래로 움직이지 않았습니다.
7. **리모컨의 대기열 사본은 신뢰하지 마세요.** 앱을 켠 직후·재연결 직후에는 비어 있습니다. 판단은 아이패드(`managedQueue`)에서 합니다.
8. 새 푸시가 이전 CI 를 취소하므로, 컴파일 확인이 중요한 변경은 결과를 보고 다음 푸시를 하는 편이 안전합니다.
9. **`AppModel` 은 `@MainActor` 가 아닙니다.** 그래서 새 클래스(`FWPlayerClient`)도 MainActor 로 표시하지 않고 상태 변경을 메인 큐에서 합니다(동기 호출이 MainActor 격리 오류가 됩니다). `@Published` 의 sink 는 값이 **바뀌기 직전**에 불리므로, 새 값을 읽으려면 `DispatchQueue.main.async` 로 한 박자 뒤에 읽습니다.
10. `AppModel` 의 `private` 멤버는 **다른 파일의 extension 에서 못 씁니다**(`updateAccent`, `updateLyrics` 를 internal 로 바꿈). 새 저장 속성은 클래스 본문(`AppModel.swift`)에 두어야 합니다.
11. **PhoneToPad 에는 백그라운드 모드가 없습니다**(`UIBackgroundModes` 없음). 아이패드 재생 화면이 화면 꺼짐을 막아(`isIdleTimerDisabled`) 앱을 앞에 둡니다. 다른 앱으로 넘어가면 명령 수신이 끊길 가능성이 높습니다(기기 확인 전). FWPlayer 는 `audio` 백그라운드 모드와 무음 재생(`BackgroundAudioKeepAlive`)으로 유지합니다.

## 8. 열려 있는 일 / 다음 후보

- **build 99 CI 는 세 항목(Logic tests, iOS Simulator, Mac Catalyst) 모두 통과**했습니다. 사용자의 기기 확인 결과를 기다리는 중입니다(아이폰·아이패드 **둘 다** build 99 로 설치해야 대기열 동작이 보입니다).
- **사용자에게 물어 두고 답을 못 받은 것**: 앨범 화면의 "재생"/"셔플" 버튼도 대기열을 새로 만들지(현재) 아니면 대기열 앞에 넣을지. 지금은 "앨범을 처음부터 새로 재생"이 맞다고 보고 덮어쓰는 동작을 유지했습니다.
- **대기열을 덮어쓰는 경로가 더 남아 있는지** 점검 대상: `MusicLibraryProvider.play()` 의 `managedQueue = []` 분기들(컬렉션·카탈로그 앨범·store ID 재생), 보관함의 앨범·플레이리스트 상세 "재생/셔플" 버튼. 곡을 고르는 모든 경로는 `AppModel.playNow` / `keepQueue` 를 쓰는지 확인하세요.
- **정정과 확인(SACD30N)**: PhoneToPad 에는 이미 **"리모콘" 탭(`SACD30nRemoteView`, 패키지 `mrnoh99/SACD30N` 의 `SACD30nKit`)이 있고, 이것이 SACD 30n 을 네트워크로 직접 제어하는 완성된 리모컨**입니다(`project.yml` 의 `packages`, revision 고정). 앞서 "SACD 30n 직접 제어는 확인 필요, 진단 기능을 만들자"고 답한 것은 이 패키지를 놓친 **틀린 전제**였습니다. 읽어서 확인한 것: **TCP 23 Marantz IP 제어**(`PW`, `SI`(입력), `MV`(볼륨), `MU`, 리모컨 코드 에뮬레이션 `RCRC…`, `BD`)와 **TCP 1255 HEOS CLI**(기기 이름·연결 확인, 23번이 끊겼을 때 재생·입력 대체), WiiM Mini·SA-15S1·Marantz MODEL 30 제어. HEOS 이벤트로 현재 재생 정보를 받습니다. **SACD 의 실제 입력 샘플레이트를 읽는 코드는 없습니다**(소스에서 sample/kHz 관련 처리 없음). 이 패키지를 고친 뒤에는 **`CLAUDE.md` 규칙대로 PhoneToPad 의 `SACD30nKit` 고정 리비전**(`project.pbxproj` 의 `revision`, `project.yml` 의 `revision`)을 새 커밋으로 바꾸고 빌드 번호를 올려야 합니다(FWPlayerRemote 도 마찬가지). 이 세션은 SACD30N 을 읽기만 할 수 있습니다.
- **샘플레이트 표시가 SACD 와 다르다는 사용자 보고(미해결)**: 사용자가 "SACD 에는 제대로 표시됨, PhoneToPad 에서 연결 시 표시되는 샘플레이트가 다르다"고 했습니다(아이패드 분할 화면에서 FWPlayer 가 192 kHz 곡을 재생하는데 FWPlayer 가 **"출력 44.1 kHz ≠ 트랙 192 kHz"** 경고를 띄운 스크린샷). 어느 화면을 말하는지는 아직 확인하지 못했습니다. 앱의 샘플레이트 표시는 모두 **참고값**입니다: ① Apple Music 재생 → 아이패드 PhoneToPad 앱의 `AVAudioSession.sampleRate`(Music 은 별도 프로세스라 DAC 가 받는 실제 값과 다를 수 있음, `AppModel.currentOutput` 주석) ② 파일 재생 → FWPlayer 가 보낸 `audioFormat` 문자열(**곡의 형식**, DAC 출력이 아님) ③ FWPlayer 자체 경고 → FWPlayer 프로세스의 `AVAudioSession.sampleRate`. **실제 값은 SACD 앞면 표시뿐**입니다. 후보 대응: 표시 문구를 더 정직하게(미니 플레이어의 "96 kHz" 같은 라벨 제거·"곡 형식"으로 표기), SACD 의 IP 제어로 실제 입력 속도를 읽을 수 있는지 조사(미확인), FWPlayer 쪽 확인 표시 개선(FWPlayer push 권한 필요).
- 다른 후보(사용자가 순서를 고르는 중): 취침 타이머(쉬움), 자주 들은 곡 통계, 스테이션 시작, 예약 재생, 볼륨 버튼 연동, Siri 단축어. 막힌 것: 즐겨찾기 해제, 시스템 큐 즉시 편집, 이퀄라이저/크로스페이드, 시간 동기화 가사.
- 구조 개선: 큰 파일 분리, README 에 최신 기능 반영, UI 테스트(가짜 재생 장치 필요).

## 9. 외장하드(파일) 재생 연동 — FWPlayer (build 100~102)

### 9.1 배경과 결정
- 사용자 목표: **FWPlayer**(`mrnoh99/FWPlayer`: FLAC/WAV/DSD/SACD ISO 를 읽어 USB DAC 로 비트퍼펙트 재생, SMB·폴더 소스)의 기능을 PhoneToPad 에 통합. 외장하드는 **공유기·NAS·PC·Mac 에 연결해 SMB 공유로** 쓴다고 사용자가 정했습니다(아이패드 포트에 직접 꽂는 방식 아님).
- 관련 저장소 4개: PhoneToPad(Apple Music 리모컨/플레이어), **FWPlayer**(파일 재생 앱, 아이패드·아이폰·Mac Catalyst, 약 1만 4천 줄), **FWPlayerRemote**(FWPlayer 전용 리모컨, 약 3,300줄, 프로토콜 파일은 FWPlayer 와 글자까지 같음을 확인), **SACD30N**(PhoneToPad 의 "리모콘" 탭이 쓰는 패키지).
- 사용자 요구: "PhoneToPad 와 FWRemote 의 작동 방식이 다르니 **PhoneToPad 의 UI 등을 우선**으로 처리". → FWPlayerRemote 화면을 가져오지 않고, **FWPlayer 상태를 PhoneToPad 가 이미 쓰는 구조로 바꿔 넣는 어댑터**로 구현했습니다.
- 방식 비교(사용자에게 제안한 것): **A** 리모컨만 통합(FWPlayer 그대로, 선택·구현함) / **B** 아이패드 앱 하나로 합치기 / **C** 엔진을 공용 패키지로 분리 / **D** FWPlayer 에 Apple Music 제어 이식.
- **B안의 문제점**(분석만 하고 하지 않음): 두 엔진용 구조 개편(`systemMusicPlayer` 기준인 대기열 기능 전체), 오디오 세션·볼륨·Now Playing 소유권 충돌, **소리·DAC 샘플레이트 회귀를 이 환경에서 검증 불가**, 번들 ID 가 달라 FWPlayer 의 플레이리스트·SMB 설정·키체인·폴더 북마크를 못 옮김, `pbxproj` 수동 편집(C 소스 DST, SMBClient 패키지, 브리징 헤더 병합, 엔타이틀먼트·plist 키), FWPlayer 통신에는 암호화가 없음(PhoneToPad 는 AES-GCM), GPL v2 DST 디코더(개인용만 가능), 저장소 분산, 역할 모델 불일치. 이름 충돌은 의외로 6개(`ContentView`, `Haptics`, `PlayerView`, `QueueView`, `RemoteCommand`, `SyncedLyricsView`)뿐. 이득은 백그라운드 문제 해소와 연결·PIN 통일. **권장은 A 로 시작하고, 불편이 크면 C(SACD30nKit 처럼 패키지로 분리) 후 B.**
- **샘플레이트**: 소리는 FWPlayer 가 내므로 FWPlayer 의 처리(곡 헤더의 샘플레이트를 오디오 세션에 요청·재확인, 비트퍼펙트·DoP 때 앱 볼륨 100%, DSD64/128 은 DoP, DSD256+ 는 PCM 변환)가 **그대로 유지되는 구조**입니다. iOS 에서 샘플레이트는 "요청"이라 DAC 지원에 달려 있습니다. DoP 는 **시스템 볼륨이 최대**여야 합니다.
- **동시 실행**: Music 앱은 어느 경우에도 열 필요가 없습니다. Apple Music 재생엔 아이패드 PhoneToPad 가 **앞에** 있어야 하고(11번 함정), 파일 재생엔 아이패드 FWPlayer 가 켜져 있어야 합니다. 두 엔진은 **같은 DAC 로 동시에** 소리를 낼 수 없습니다. 아이패드에서 앱을 오가는 불편은 분할 화면(Split View)이 가장 안전합니다.
- **백그라운드 질문**(사용자가 "PhoneToPad 에 background 설정이 가능한가?"): `UIBackgroundModes=audio` + FWPlayer 와 같은 무음 재생으로 가능하지만 **DAC 샘플레이트가 흔들리거나 FWPlayer 와 세션이 충돌할 위험**이 있어, "실험 옵션(기본 꺼짐)으로 출력 메뉴에 스위치"를 제안했고 **사용자 답을 아직 못 받았습니다.**

### 9.2 구현된 구조
```
아이폰 PhoneToPad(리모컨) ──① 기존 연결(암호화, PIN)──→ 아이패드 PhoneToPad(플레이어)  → Apple Music
                         └─② 새 연결(_fwplayer._tcp)──→ 아이패드 FWPlayer              → 외장하드(SMB) → USB DAC
```
- **연결**(`FWPlayerClient`): `NWBrowser` 로 `_fwplayer._tcp` 찾기 → 마지막에 쓴 플레이어(또는 하나뿐이면 그것)에 자동 연결 → `pairingRequired` 를 받으면 키체인(`FWPINStore`)의 PIN 으로 인증, 없으면 `needsPINEntry`(화면에서 PIN 입력) → `authResult` 성공 시 `requestLibrary`. TCP keepalive, 6초 연결 감시, 5초 무응답 감시, 백오프 재연결, 앱이 앞/뒤로 갈 때 재연결·끊기. 리모컨 역할일 때만 시작(`startRemote`/`resumeNetworkingIfNeeded`), `resetRole` 에서 중지.
- **표시 어댑터**: `AppModel.activeEngine`(`.appleMusic`/`.files`). `fw.$state` 등이 바뀌면 `applyFilesNowPlayingIfActive()` 가 `FWMapping.nowPlaying/position` 으로 `app.nowPlaying`/`app.playback` 을 채웁니다 → **미니 플레이어·재생 화면·진행바가 그대로 동작**. 반복 모드 번호가 반대라 변환(FW 0끔/1전체/2한곡 ↔ PhoneToPad 0끔/1한곡/2전체). 출력 정보는 `AudioOutputInfo(portType: "FWPlayer", portName: 음원 형식 문자열)` 로 넣고 `outputLines` 가 "음원 형식(FWPlayer가 알려 준 값)"으로 표시(아이패드 오디오 세션 값이 아님을 구별).
- **명령 라우팅**: 파일 엔진이 활성일 때 `sendCommand`(재생/일시정지/이전/다음/셔플/반복/볼륨 ±/동기화/대기열 요청), `sendVolume`, `sendSeek` 는 FWPlayer 로 갑니다. `requireConnection()` 은 활성 엔진의 연결(`engineConnected`)을 봅니다. 그 밖의 라이브러리 요청은 계속 아이패드 PhoneToPad 로.
- **엔진 전환 규칙**: 파일 재생 시작(`playFiles`/`playFolderFiles`) → `prepareFilesEngine()`(Apple Music 재생 중이면 `.pause` 전송) 후 `.files`. Apple Music 재생 시작(`playLibrary` 첫 줄 `prepareAppleMusicEngine()`) → FWPlayer 재생 중이면 `pause` 후 `.appleMusic`. **자동 전환**: FWPlayer 가 `isPlaying` 으로 보고하면 `.files`, 아이패드 PhoneToPad 의 곡 정보가 `isPlaying` 이면 `.appleMusic` 으로 되돌림. 사용자가 직접 바꾼 뒤 3초(`engineGuardUntil`) 동안은 옛 상태가 되돌리지 않게 자동 전환을 막음. 파일 재생 중 아이패드 PhoneToPad 의 일시정지 상태 곡 정보는 무시(화면 덮어쓰기 방지).
- **화면**(`FilesViews.swift`): 보관함 첫 화면에 "외장하드(파일)" 행 → `FilesRoute`(`.root`/`.folder`/`.playlist`) 로 이동. 첫 화면: 연결 상태 줄(PIN 입력·다시 찾기·플레이어 선택)·음악 소스·FWPlayer 플레이리스트. 폴더: 소스 루트 경로는 **빈 문자열 `""`**(FWPlayerRemote 코드 확인), 폴더/오디오 행, 곡 탭=그 폴더에서 여기부터 재생(`setQueue`), ⋯ 메뉴와 스와이프는 다른 목록과 같은 모양(지금 재생/여기부터 재생/다음에 재생/대기열에 추가), 폴더 전체 재생. **대기열 버튼**은 파일 재생 중이면 `FilesQueueView`(FWPlayer 대기열, 삭제·이동·모두 지우기 바로 반영).
- **프로토콜 호환**: JSON 에는 타입 이름이 들어가지 않고 케이스·필드 이름만 쓰이므로 `FW` 접두사를 붙여도 FWPlayer 와 통신이 같다고 판단했고, 테스트(`FWMappingTests`)로 케이스 이름과 옛 플레이어 호환(새 필드 누락)을 확인합니다. FWPlayer 가 프로토콜 버전(`fwRemoteProtocolVersion`, 현재 13)을 올리면 `FWProtocol.swift` 도 같은 내용으로 갱신해야 하고, 버전이 다르면 화면에 안내문이 뜹니다.

- **연결 속도 개선(build 101)**: 사용자가 "연결에 시간이 걸린다"고 하며 로그를 줬습니다(찾기가 `-65539 NoMemory` 로 실패한 뒤 재시도 없이 멈춤, 같은 서비스로 연결을 두 번 만듦, 연결 후 인사 응답 없음). 고친 것: ① 찾기·연결을 PhoneToPad LAN 처럼 `includePeerToPeer=false`(같은 공유기 경로만; FWPlayer 서버는 true 로 광고) ② **지난번에 연결한 IPv4 주소를 UserDefaults 에 기억**해 첫 시도를 그 주소로 바로(안 되면 Bonjour 주소로) ③ 찾기 실패 시 2~10초 백오프로 자동 재시작 ④ 같은 플레이어는 이름으로 알아봐 연결을 다시 만들지 않음, `rescan()` 은 0.6초 쉰 뒤 새로 시작 ⑤ 응답 감시 4초, 연결 단계를 로그에 남김(`TCP 연결됨 — 인사 대기`, `연결 대기`, `4초 안에 응답이 없어…`). **기기에서 빨라졌는지는 미확인**이고, 처음 연결할 때는 기억한 주소가 없습니다.
- **행 모양 통일(build 102)**: 사용자 요청("fwplayer 를 재생할 때 재생 리스트의 row 의 모양을 phonetopad 와 동일하게"). 폴더 목록·FWPlayer 플레이리스트·파일 대기열의 곡 행을 PhoneToPad 와 같은 구성(☆ · 앨범아트 자리 · 제목/부제 · 길이 · ⋯)으로 만들었습니다(`FileSongRow`, `FileStar`). 재생 중인 곡은 앨범아트 위 스피커 배지, 앨범아트는 FWPlayer 가 **현재 곡에 대해서만** 보내서 나머지는 음표 자리. **파일 대기열 화면(`FilesQueueView`)은 PhoneToPad 대기열 화면과 같은 구성**: 위에 반복/셔플/처음부터 재생, "재생한 곡"(대기열에서 현재 곡 **위쪽**, 흐리게)과 "재생 대기열"(현재 곡부터) 두 섹션, 행은 ☆ · 곡 · ⋯ · ≡(끌어서 이동, 현재 곡 위로는 불가), 스와이프 삭제, 길게 누르기/⋯ 메뉴(지금 재생·다음에 재생·대기열에 추가·위/아래로 이동·제거). FWPlayer 의 `moveQueue(from:to:)` 는 "이 번호 **앞으로**" 이므로 아래로 갈 때 `to+1`. **즐겨찾기는 FWPlayer 의 Favorites 플레이리스트**(`fwFavoritesPlaylistID`)로, Apple Music 과 달리 **해제도 됩니다**(`FWPlayerClient.toggleFavorite`, 누르면 화면 먼저 바꾸고 0.8초 뒤 목록을 다시 받아 확정). 재생 화면 제목 줄에도 파일 재생 중에는 이 별이 나옵니다(`FilesNowPlayingStar`).

### 9.3 확인 순서 (사용자에게 안내한 것)
아이패드에 FWPlayer 실행·SMB 공유 등록, 아이폰은 build 100:
① 보관함 → 외장하드(파일) → "FWPlayer 연결됨"(PIN 필요하면 FWPlayer 화면의 PIN) ② 음악 소스 목록 ③ 폴더 탐색·곡 탭 재생(Now Playing 열림) ④ 재생 화면 정보·버튼이 FWPlayer 를 조종 ⑤ 파일↔Apple Music 전환 시 반대쪽이 멈춤 ⑥ 파일 재생 중 대기열 버튼이 FWPlayer 대기열.
문제 시 **연결 진단의 아이폰 로그 `[FWPlayer]`, `[엔진]` 줄**과 막힌 단계를 받습니다. FWPlayer 커밋 메시지에 "fixed-PIN … enter 4822 once" 라는 문구가 있었으나 **확인하지 않았습니다**(PIN 은 FWPlayer 화면에 표시된다고 문서에 있음).

### 9.4 아직 안 한 것 / 다음 계획
1. **곡 탭 시 파일 대기열 유지**: Apple Music 쪽의 "새 곡 맨 앞, 듣던 곡과 기존 대기열 뒤로"를 파일에도. 후보 방식은 `playNext([새 곡, 듣던 곡])` 후 `next`(듣던 곡은 `FWMapping.queueTrack(from:)` 로 다시 만듦). **FWPlayer 의 `playNext` 다곡 순서와 `clearQueue` 가 지금 곡을 멈추는지 미확인** — FWPlayer 소스(`AudioPlayer.swift` 의 `playNext`, `clearQueue`, `next`)와 FWPlayerRemote 화면 코드를 먼저 확인할 것.
2. 파일 쪽 **이전 곡 버튼과 재생한 곡 목록 동작**(대기열 화면의 "재생한 곡"은 build 102 에서 대기열의 현재 곡 위쪽으로 이미 보여 주고 있음. FWPlayer 의 별도 `state.history`(최근순 재생 이력)는 아직 쓰지 않음). FWPlayer `previous` 는 대기열 안에서 한 칸 위(3초 넘게 들었으면 처음부터, **첫 곡에서는 마지막 곡으로 돌아감**)이고, 재생한 곡 목록은 별개입니다.
3. 파일 대기열을 **플레이리스트로 저장**(`createPlaylist`), 외장하드 **검색**(`search` 명령, 응답 `searchResults` 는 지금 클라이언트가 무시). (즐겨찾기는 build 102 에서 구현.)
4. **볼륨 잠금**: DoP/비트퍼펙트 재생 중 PhoneToPad 볼륨 슬라이더를 잠그기(지금은 값만 FWPlayer 로 보냄). 시스템 볼륨을 최대로 올리는 주체(사용자 수동 vs PhoneToPad 의 기존 볼륨 명령)는 미확정.
5. **DAC 샘플레이트 확인 표시**: FWPlayer `PlaybackState` 에는 `audioFormat` 한 줄뿐이라 DAC 가 실제로 그 속도인지 PhoneToPad 에서 모름. `outputSampleRate`/`isRateMismatched` 선택 필드를 FWPlayer 에 추가해야 함(**FWPlayer push 권한 필요**).
6. 보관함의 Apple Music 목록 화면들은 아직 아이패드 PhoneToPad 연결(`net.isConnected`)을 기준으로 활성/비활성을 정합니다. 파일만 쓰는 경우의 표시 점검.
7. 백그라운드 유지 실험 스위치(9.1 질문의 답을 받은 뒤), 앨범/아티스트 보기(FWPlayer 가 태그 색인을 만들어 보내야 해서 큰 작업), README 갱신.
8. 사용자에게 아직 묻지 않았거나 답을 못 받은 것: 아이패드 기종(Lightning/USB-C), SMB 를 둘 장치, 두 엔진 대기열을 위 스위치로 전환할지 활성 엔진만 보일지(활성 엔진만이 기본), 앱 하나 통합(B안)을 장기적으로 원하는지.

### 9.5 주의
- 구현 직후라 **기기 동작은 전혀 확인되지 않았습니다.** CI(컴파일·단위 테스트)만 통과.
- FWPlayer 통신은 **암호화가 없는 LAN TCP + PIN** 입니다(FWPlayer 쪽 코드에서 암호화 키워드를 찾지 못함). 가정용 전제입니다.
- 목록은 **폴더 단위**입니다(FWPlayer 가 목록에 이름·폴더 여부·크기만 보냄. 곡 정보·앨범아트는 재생한 곡에만 옴).
- GPL v2 DST 디코더는 FWPlayer 에만 있고 PhoneToPad 에는 들어가지 않았습니다(A안의 장점).

## 10. 빠른 시작

```
cd /home/user/PhoneToPad
git log --oneline -10                      # 최근 작업 확인
grep -n CURRENT_PROJECT_VERSION project.yml  # 현재 빌드 번호
# 변경 → 빌드 번호 올리기(project.yml 1곳 + project.pbxproj 2곳) → 커밋 → 푸시 → CI 확인
```
사용자에게 보고할 때는 (1) 무엇을 바꿨는지, (2) 원인이 코드에서 확인된 것인지 추정인지, (3) CI 결과, (4) 기기에서 확인할 순서를 적고, 확인 전인 것은 "아직 확인되지 않았습니다"라고 분명히 말합니다.

## 11. 샘플레이트 표시 정정 (build 103)
- 증상: FWPlayer 로 96kHz 재생 뒤 Apple Music(44.1)을 틀어도 Now Playing 이 96 으로 남음(SACD 화면은 44).
- 원인(추정): 아이패드 PhoneToPad 의 `AVAudioSession.sampleRate` 는 비활성 세션 값이라 마지막 값이 남음. Music 앱의 실제 출력 레이트는 읽을 수 없음.
- 조치: Apple Music 경로는 샘플레이트를 보내지 않음(`currentOutput()` sampleRate=nil). 파일 재생은 FWPlayer 가 준 형식 문자열 유지. 실제 값은 SACD 화면이 기준.

## 12. 운용 권장 (기기 확인)
- iPad 에서 PhoneToPad 와 FWPlayer 를 화면 분할로 둘 다 foreground 에 두는 구성이 가장 안정적(사용자 확인). 기본 운용 방식으로 문서화.
- 단, 두 엔진이 같은 DAC 를 동시에 재생하지 않도록 한쪽만 활성(엔진 전환 로직 유지).
- background 유지 옵션(실험 스위치)은 필요성이 낮아져 보류.
- build 103 기기 확인: Apple Music 재생 중 샘플레이트 숫자를 숨기는 동작이 정상(FWPlayer 96 뒤에도 96 이 남지 않음).

## 13. 백그라운드 유지 (build 104)
- `BackgroundKeepAlive`: 무음 오디오(.playback + mixWithOthers) 반복으로 앱이 멈추지 않게 함. Info.plist `UIBackgroundModes=audio`.
- 기본값: 리모컨(아이폰) 켜짐, 플레이어(아이패드) 꺼짐(DAC 샘플레이트 간섭 우려; 아이패드는 화면 분할 권장). 토글: 연결 진단 화면 › 백그라운드.
- 켜진 상태에서는 백그라운드 진입 시 FWPlayer 연결을 끊지 않음(ContentView).
- 미검증: 기기에서 잠금/다른 앱 전환 후 연결 유지 여부. 무음 세션이 Music 재생·SACD 레이트에 영향을 주는지 확인 필요.

## 14. FWPlayer 백그라운드 연결 (FWPlayer PR #61, build 73, 머지됨)
- 증상: FWPlayer 가 background 면 PhoneToPad 가 찾지 못함(앞으로 오면 즉시 연결).
- 조사: FWPlayer 에는 이미 "Stay on in background"(기본 켜짐) + 무음 재생(`BackgroundAudioKeepAlive`)이 있었다. 빈틈: 무음 재생이 `.playback`(비혼합)이라 아이패드에서 Apple Music 을 틀면 끊기고, 끊긴 뒤 재시작 코드가 없어 앱이 멈춰 Bonjour 광고가 사라짐(추정, 기기 미검증).
- 수정: 대기 중 무음 재생을 `mixWithOthers` 로 / 인터럽션 종료 시 재시작 / `active` 플래그 대신 플레이어 상태로 판단 / 실제 재생 시작 시 비혼합 카테고리로 복원(DAC 경로 불변). `AudioPlayer.swift`, `AudioPlayer+System.swift`.
- CI 5개 통과(빌드 3, 단위 테스트, FWPlayerRemote 프로토콜 일치) 후 squash 머지. FWPlayerRemote 영향 없음(프로토콜·네트워크 불변).
- 위험/미검증: 대기 중 무음 재생이 44.1 kHz 라 Apple Music DAC 재생 시 레이트에 영향 가능. 기기에서 (1) 대기 중 FWPlayer 가 Apple Music 재생 뒤에도 찾아지는지 (2) 고해상도 곡의 SACD 표시 레이트가 곡 값인지 확인 필요.
- 이 저장소 작업 방식: CI 는 `main` push/PR 에서만 실행 → 브랜치 push 후 PR 로 CI 확인 뒤 머지. `FWPLAYER_CHANGES.md` 는 요청 원문(구현 완료).

## 15. 이번 구간 요약 (build 103~105)
- 103: Apple Music 재생 중 샘플레이트 숫자 숨김(비활성 세션 값이 96 으로 남던 문제) — 기기 확인됨.
- 104: PhoneToPad 백그라운드 유지(무음 오디오, 리모컨 기본 켜짐/플레이어 기본 꺼짐, 연결 진단의 토글). 기기 미검증.
- 105: 앱이 앞으로 돌아올 때 찾은 FWPlayer 가 없으면 Bonjour 찾기 재시작.
- 운용: iPad 화면 분할이 가장 안정적(사용자 확인).
- 남은 일: build 104/105 와 FWPlayer build 73 기기 검증, 95~102 기능 기기 검증, 파일 큐의 "탭하면 큐 유지"/기록/재생목록 저장/검색 미구현.
