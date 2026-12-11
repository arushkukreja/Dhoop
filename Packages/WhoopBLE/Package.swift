// swift-tools-version: 5.9
// Vendored copy of WhoopBLE (MIT, https://github.com/Asherlc/whoop-ble-swift, tag 0.1.9)
// with Expo bridge files removed and a small public extension for device info.
import PackageDescription

let package = Package(
    name: "WhoopBLE",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "WhoopBLE", targets: ["WhoopBLE"]),
    ],
    targets: [
        .target(name: "WhoopBLE", path: "Sources/WhoopBLE"),
    ]
)
