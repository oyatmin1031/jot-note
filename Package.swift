// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "JotNote",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "JotNoteCore",
            targets: ["JotNoteCore"]
        ),
        .executable(
            name: "JotNote",
            targets: ["JotNoteApp"]
        )
    ],
    targets: [
        .target(
            name: "JotNoteCore",
            path: "Sources/JotNoteCore"
        ),
        .executableTarget(
            name: "JotNoteApp",
            dependencies: ["JotNoteCore"],
            path: "Sources/JotNoteApp"
        ),
        .testTarget(
            name: "JotNoteCoreTests",
            dependencies: ["JotNoteCore"],
            path: "Tests/JotNoteCoreTests"
        )
    ]
)
