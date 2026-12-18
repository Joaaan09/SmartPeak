// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BandBridge",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "BandProtocol", targets: ["BandProtocol"]),
        .library(name: "BandBridge", targets: ["BandBridge"]),
    ],
    targets: [
        // Protocolo puro, sin Bluetooth: se prueba sin iPhone.
        .target(name: "BandProtocol"),
        .target(name: "BandBridge", dependencies: ["BandProtocol"]),
        .testTarget(name: "BandProtocolTests", dependencies: ["BandProtocol"]),
    ]
)
