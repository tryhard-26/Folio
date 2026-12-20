// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Folio",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Folio", targets: ["Folio"])
    ],
    targets: [
        .target(
            name: "FolioCoreFFI",
            path: "Sources/FolioCoreFFI",
            publicHeadersPath: "."
        ),
        .executableTarget(
            name: "Folio",
            dependencies: ["FolioCoreFFI"],
            path: "Sources/Folio",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("ImageIO"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
