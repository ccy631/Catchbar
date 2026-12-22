// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Catchbar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Catchbar", targets: ["Catchbar"])
    ],
    targets: [
        .executableTarget(
            name: "Catchbar",
            path: "Sources/Catchbar"
        ),
        .testTarget(
            name: "CatchbarTests",
            dependencies: ["Catchbar"],
            path: "Tests/CatchbarTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
