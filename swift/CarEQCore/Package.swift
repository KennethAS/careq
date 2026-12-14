// swift-tools-version:5.9
// Ren Swift (kun Foundation) slik at kjernen bygger både på iOS og Linux.
import PackageDescription

let package = Package(
    name: "CarEQCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "CarEQCore", targets: ["CarEQCore"]),
        .executable(name: "careq-cli", targets: ["careq-cli"]),
    ],
    targets: [
        .target(name: "CarEQCore"),
        .executableTarget(name: "careq-cli", dependencies: ["CarEQCore"]),
    ]
)
