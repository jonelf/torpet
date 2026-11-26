// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TorpetWeather",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "TorpetWeather", path: "Sources/TorpetWeather"),
    ],
    swiftLanguageModes: [.v5]
)
