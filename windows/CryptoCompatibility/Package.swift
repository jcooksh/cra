// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CraWindowsCrypto",
    products: [
        .library(name: "CraWindowsCrypto", type: .static, targets: ["CraCryptoRuntime"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", revision: "b0b1963823fe828065ef49c09c8c9489f43cf7be"),
    ],
    targets: [
        .target(name: "CraCryptoRuntime", dependencies: [.product(name: "Crypto", package: "swift-crypto")]),
    ]
)
