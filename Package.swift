// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TonoTap",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TonoTap", targets: ["TonoTap"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift", from: "1.1.1")
    ],
    targets: [
        .executableTarget(
            name: "TonoTap",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift")
            ],
            path: "TonoTap",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "TonoTapTests",
            dependencies: ["TonoTap"],
            path: "Tests/TonoTapTests"
        ),

    ]
)
