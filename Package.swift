// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Itda",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ItdaKit", targets: ["ItdaKit"]),
        .executable(name: "itda", targets: ["itda"]),
        .executable(name: "ItdaApp", targets: ["ItdaApp"]),
    ],
    targets: [
        .target(name: "ItdaKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "itda",
            dependencies: ["ItdaKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "ItdaApp",
            dependencies: ["ItdaKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ItdaKitTests",
            dependencies: ["ItdaKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
