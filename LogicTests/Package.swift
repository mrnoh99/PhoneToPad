// swift-tools-version:5.9
import PackageDescription

// 앱의 순수 로직(프로토콜 메시지 · LAN 프레임 암호화 · 내 순서)만 따로 빌드해 테스트한다.
// 소스는 앱 폴더(AppleMusicRemote)의 파일을 심볼릭 링크로 그대로 가리킨다 — 복사본이 아니다.
let package = Package(
    name: "PhoneToPadLogic",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PhoneToPadLogic", path: "Sources/PhoneToPadLogic"),
        .testTarget(name: "PhoneToPadLogicTests",
                    dependencies: ["PhoneToPadLogic"],
                    path: "Tests/PhoneToPadLogicTests"),
    ]
)
