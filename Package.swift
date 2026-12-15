// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Audify",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Audify", targets: ["Audify"])
    ],
    targets: [
        .executableTarget(
            name: "Audify",
            path: "Sources/Audify",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "AudifyTests",
            dependencies: ["Audify"],
            path: "Tests/AudifyTests"
        )
    ]
)
