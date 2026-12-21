// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "GPULantern",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "GPULantern", targets: ["GPULantern"]),
    ],
    dependencies: [
        .package(path: "Shared/NVBeaconCore"),
    ],
    targets: [
        .executableTarget(
            name: "GPULantern",
            dependencies: [
                .product(name: "NVBeaconCore", package: "NVBeaconCore"),
            ]
        ),
        .testTarget(
            name: "GPULanternTests",
            dependencies: ["GPULantern"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
