// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XuanSiDesk",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "XuanSiDesk", targets: ["XuanSiDeskApp"])
    ],
    targets: [
        .target(
            name: "DisplayBridge",
            path: "Sources/DisplayBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .target(
            name: "CXuanSiCore",
            path: "Sources/CXuanSiCore",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "XuanSiDeskApp",
            dependencies: ["DisplayBridge", "CXuanSiCore"],
            path: "Sources/XuanSiDeskApp",
            linkerSettings: [
                .unsafeFlags([
                    "-L../../rust/target/release",
                    "-lxuansi_core"
                ]),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Security")
            ]
        )
    ]
)
