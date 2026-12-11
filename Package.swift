// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Caipora",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "CaiporaCore", targets: ["CaiporaCore"]),
        .executable(name: "CaiporaApp", targets: ["CaiporaApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.18"),
    ],
    targets: [
        .target(
            name: "CaiporaCore",
            dependencies: [
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ]
        ),
        .executableTarget(
            name: "CaiporaApp",
            dependencies: ["CaiporaCore"],
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "CaiporaCoreTests",
            dependencies: ["CaiporaCore"]
        ),
    ]
)
