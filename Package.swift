// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "mac-reminders-cli",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "reminders", path: "Sources/reminders")
    ]
)
