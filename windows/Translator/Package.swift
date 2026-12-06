// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CraButtonActionsTranslator",
    platforms: [.macOS(.v10_15)],
    products: [.executable(name: "translate-button-actions", targets: ["ButtonActions"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "602.0.0")],
    targets: [
        .executableTarget(
            name: "ButtonActions",
            dependencies: [
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftSyntax", package: "swift-syntax")
            ],
            path: ".",
            exclude: ["Package.swift", "Tests"],
            sources: ["main.swift", "DisplayLink.swift", "ApplicationActions.swift", "NotificationActions.swift"]
        ),
        .testTarget(
            name: "TranslatorTests",
            dependencies: ["ButtonActions"],
            path: "Tests",
            exclude: ["application_actions.py"],
            sources: ["TranslatorTests.swift"]
        )
    ],
    swiftLanguageModes: [.v5]
)
