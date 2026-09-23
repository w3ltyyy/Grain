// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GrainKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "GrainCore", targets: ["GrainCore"]),
        .library(name: "GrainRelease", targets: ["GrainRelease"]),
        .library(name: "GrainIndexers", targets: ["GrainIndexers"]),
        .library(name: "GrainTorrent", targets: ["GrainTorrent"]),
        .library(name: "GrainMetadata", targets: ["GrainMetadata"]),
        .library(name: "GrainPlayer", targets: ["GrainPlayer"]),
        .library(name: "GrainLibrary", targets: ["GrainLibrary"]),
    ],
    targets: [
        .target(name: "GrainCore"),
        .target(name: "GrainRelease", dependencies: ["GrainCore"]),
        .target(name: "GrainIndexers", dependencies: ["GrainCore", "GrainRelease"]),
        .target(name: "GrainMetadata"),
        // Плеер на VLCKit: только он читает MKV с несколькими дорожками.
        // Как и движок, поставляется только под iOS, поэтому зависимость
        // условная, а подбор дорожек проверяется тестами на Mac.
        .binaryTarget(name: "MobileVLCKit", path: "Frameworks/MobileVLCKit.xcframework"),
        // Видеоколбэки libvlc — для «картинки в картинке».
        .target(name: "CVLCVideo"),
        .target(
            name: "GrainPlayer",
            dependencies: [
                .target(name: "MobileVLCKit", condition: .when(platforms: [.iOS])),
                .target(name: "CVLCVideo", condition: .when(platforms: [.iOS])),
            ]
        ),
        .testTarget(name: "GrainPlayerTests", dependencies: ["GrainPlayer"]),
        .target(name: "GrainLibrary", dependencies: ["GrainCore", "GrainMetadata"]),
        .testTarget(name: "GrainLibraryTests", dependencies: ["GrainLibrary"]),
        .testTarget(
            name: "GrainMetadataTests",
            dependencies: ["GrainMetadata"],
            resources: [.copy("Fixtures")]
        ),
        // Поставляется только под iOS: слайсов macOS в xcframework нет.
        // Поэтому зависимость условная, а код закрыт `#if canImport`, —
        // иначе пакет перестал бы собираться и тестироваться на Mac.
        .binaryTarget(name: "TorrServerKit", path: "Frameworks/TorrServerKit.xcframework"),
        .target(
            name: "GrainTorrent",
            dependencies: [
                "GrainCore",
                .target(name: "TorrServerKit", condition: .when(platforms: [.iOS])),
            ]
        ),
        .testTarget(
            name: "GrainTorrentTests",
            dependencies: ["GrainTorrent"],
            resources: [.copy("Fixtures")]
        ),
        .executableTarget(name: "grain-harvest", dependencies: ["GrainTorrent"]),
        .executableTarget(
            name: "grain-e2e",
            dependencies: ["GrainCore", "GrainRelease", "GrainIndexers", "GrainTorrent"]
        ),
        .executableTarget(name: "grain-tsprobe", dependencies: ["GrainTorrent"]),
        .executableTarget(name: "grain-bench", dependencies: ["GrainCore", "GrainRelease"]),
        .testTarget(
            name: "GrainReleaseTests",
            dependencies: ["GrainRelease"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "GrainIndexersTests",
            dependencies: ["GrainIndexers"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
