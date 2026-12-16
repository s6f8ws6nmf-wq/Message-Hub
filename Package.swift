// swift-tools-version:5.3
import PackageDescription

let package = Package(
    name: "MessageHub",
    platforms: [.macOS(.v11)],
    targets: [
        .target(
            name: "MessageHub",
            path: "Sources/MessageHub",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
