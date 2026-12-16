// swift-tools-version:5.9
// EQKit: felles målekjerne (EQCore) + stuemodul (RoomEQ). Ren Swift (kun Foundation),
// så begge bygger både på iOS og Linux.
import PackageDescription

let package = Package(
    name: "EQKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "EQCore", targets: ["EQCore"]),
        .library(name: "RoomEQ", targets: ["RoomEQ"]),
    ],
    targets: [
        .target(name: "EQCore"),                                   // måling, analyse, tilpasning, bilprofiler
        .target(name: "RoomEQ", dependencies: ["EQCore"]),         // stue: plassering, romskanning, stueprofiler
        .testTarget(name: "EQCoreTests", dependencies: ["EQCore"],   // kjøres i CI (macOS): swift test
                    exclude: ["Fixtures"]),                    // paritet.json leses direkte fra disk
        .testTarget(name: "RoomEQTests", dependencies: ["RoomEQ"]),
    ]
)
