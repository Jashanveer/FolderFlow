// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "FolderFlow",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "FolderFlowCore", targets: ["FolderFlowCore"]),
        .executable(name: "FolderFlow", targets: ["FolderFlow"])
    ],
    targets: [
        .target(name: "FolderFlowCore"),
        .executableTarget(
            name: "FolderFlow",
            dependencies: ["FolderFlowCore"]
        ),
        .testTarget(
            name: "FolderFlowCoreTests",
            dependencies: ["FolderFlowCore"]
        )
    ]
)
