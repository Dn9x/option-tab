// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "OptionTab",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "OptionTabCore", targets: ["OptionTabCore"]),
        .executable(name: "Option-tab", targets: ["OptionTabApp"])
    ],
    targets: [
        .target(name: "OptionTabCore"),
        .executableTarget(
            name: "OptionTabApp",
            dependencies: ["OptionTabCore"]
        ),
        .testTarget(
            name: "OptionTabCoreTests",
            dependencies: ["OptionTabCore"]
        ),
        .testTarget(
            name: "OptionTabAppTests",
            dependencies: ["OptionTabApp"]
        )
    ]
)
