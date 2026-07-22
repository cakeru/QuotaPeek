// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "AIUsageMenu",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AIUsageMenu", targets: ["AIUsageMenu"]),
    ],
    targets: [
        .target(
            name: "CookieCrypto",
            path: "Sources/CookieCrypto",
            publicHeadersPath: "include"),
        .executableTarget(
            name: "AIUsageMenu",
            dependencies: ["CookieCrypto"],
            path: "Sources/AIUsageMenu"),
        .testTarget(
            name: "AIUsageMenuTests",
            dependencies: ["AIUsageMenu"],
            path: "Tests/AIUsageMenuTests"),
    ])
