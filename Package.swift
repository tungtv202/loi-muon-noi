// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Loi",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Loi", targets: ["Loi"])],
    targets: [
        .executableTarget(name: "Loi", linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("AVFoundation"),
            .linkedFramework("ScreenCaptureKit"), .linkedFramework("Carbon"),
            .linkedFramework("Security")]),
        .testTarget(name: "LoiTests", dependencies: ["Loi"])
    ],
    swiftLanguageModes: [.v5]
)
