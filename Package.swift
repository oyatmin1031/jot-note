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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")
    ],
    targets: [
        .target(
            name: "JotNoteCore",
            path: "Sources/JotNoteCore"
        ),
        .executableTarget(
            name: "JotNoteApp",
            dependencies: [
                "JotNoteCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/JotNoteApp",
            linkerSettings: [
                // The packaged app loads Sparkle.framework from Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "JotNoteCoreTests",
            dependencies: ["JotNoteCore"],
            path: "Tests/JotNoteCoreTests"
        )
    ]
)
