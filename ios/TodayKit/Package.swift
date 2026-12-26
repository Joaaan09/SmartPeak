// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TodayKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "TodayKit", targets: ["TodayKit"]),
    ],
    dependencies: [
        .package(path: "../BandBridge"),
    ],
    targets: [
        // Lo que se enseña, sin interfaz: lo usan la app y, después, los widgets. Se prueba sin iPhone.
        .target(name: "TodayKit", dependencies: [.product(name: "BandProtocol", package: "BandBridge")]),
        .testTarget(name: "TodayKitTests", dependencies: ["TodayKit"]),
    ]
)
