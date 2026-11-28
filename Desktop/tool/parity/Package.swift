// swift-tools-version: 6.0
// Writes the fixtures that keep Grain Desktop in step with the Apple apps:
// release parsing and grouping (GrainKit) and the sync snapshot format.
//
//   swift run --package-path Desktop/tool/parity parity golden Desktop/test/fixtures/release_golden.json
//   swift run --package-path Desktop/tool/parity parity write Desktop/test/fixtures/sync
//   swift run --package-path Desktop/tool/parity parity check <temp dir>   (after flutter test)
//   swift run --package-path Desktop/tool/parity parity iphone <sync url> <code>
import PackageDescription

let package = Package(
    name: "parity",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../../GrainKit")],
    targets: [.executableTarget(name: "parity", dependencies: [
        .product(name: "GrainCore", package: "GrainKit"),
        .product(name: "GrainRelease", package: "GrainKit"),
        .product(name: "GrainMetadata", package: "GrainKit"),
        .product(name: "GrainLibrary", package: "GrainKit"),
    ])]
)
