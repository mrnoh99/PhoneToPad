# PhoneToPad 인수인계 문서

다른 에이전트가 이 프로젝트를 이어받을 수 있도록 지금까지의 작업을 정리한 문서입니다.
작성 시점: build **99** (`7d8bd6c`, CI 세 항목 모두 통과). 사용자는 **한국어**로 대화합니다.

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
8. 저장소에 모델 이름 같은 식별자를 쓰지 않습니다. 커밋 트레일러는 하네스가 알려 주는 규칙을 따르세요.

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

## 8. 열려 있는 일 / 다음 후보

- **build 99 CI 는 세 항목(Logic tests, iOS Simulator, Mac Catalyst) 모두 통과**했습니다. 사용자의 기기 확인 결과를 기다리는 중입니다(아이폰·아이패드 **둘 다** build 99 로 설치해야 대기열 동작이 보입니다).
- **사용자에게 물어 두고 답을 못 받은 것**: 앨범 화면의 "재생"/"셔플" 버튼도 대기열을 새로 만들지(현재) 아니면 대기열 앞에 넣을지. 지금은 "앨범을 처음부터 새로 재생"이 맞다고 보고 덮어쓰는 동작을 유지했습니다.
- **대기열을 덮어쓰는 경로가 더 남아 있는지** 점검 대상: `MusicLibraryProvider.play()` 의 `managedQueue = []` 분기들(컬렉션·카탈로그 앨범·store ID 재생), 보관함의 앨범·플레이리스트 상세 "재생/셔플" 버튼. 곡을 고르는 모든 경로는 `AppModel.playNow` / `keepQueue` 를 쓰는지 확인하세요.
- 사용자가 "SACD 30n 을 네트워크로 직접 제어할 수 있나?"라고 물었습니다. 검색 결과: Marantz 페이지에 IP 제어·웹 제어·Wake on LAN 이 있다고 나오지만, **SACD 30n 에서 HEOS CLI(포트 1255)가 어떤 명령을 받는지는 확인하지 못함**. USB 로 들어오는 아이패드 재생은 HEOS 로 제어되지 않습니다. 제안한 첫 단계는 "연결 진단"에 **HEOS 기기 검색 + 1255 포트 연결 시험** 기능을 넣어 응답을 보는 것이며, **사용자 승인을 아직 받지 않았습니다**.
- 다른 후보(사용자가 순서를 고르는 중): 취침 타이머(쉬움), 자주 들은 곡 통계, 스테이션 시작, 예약 재생, 볼륨 버튼 연동, Siri 단축어. 막힌 것: 즐겨찾기 해제, 시스템 큐 즉시 편집, 이퀄라이저/크로스페이드, 시간 동기화 가사.
- 구조 개선: 큰 파일 분리, README 에 최신 기능 반영, UI 테스트(가짜 재생 장치 필요).

## 9. 빠른 시작

```
cd /home/user/PhoneToPad
git log --oneline -10                      # 최근 작업 확인
grep -n CURRENT_PROJECT_VERSION project.yml  # 현재 빌드 번호
# 변경 → 빌드 번호 올리기(project.yml 1곳 + project.pbxproj 2곳) → 커밋 → 푸시 → CI 확인
```
사용자에게 보고할 때는 (1) 무엇을 바꿨는지, (2) 원인이 코드에서 확인된 것인지 추정인지, (3) CI 결과, (4) 기기에서 확인할 순서를 적고, 확인 전인 것은 "아직 확인되지 않았습니다"라고 분명히 말합니다.
