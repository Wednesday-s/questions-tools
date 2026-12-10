// swift-tools-version: 5.10
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let rustLibDir = packageDir.appendingPathComponent("Vendor/lib").path

let package = Package(
    name: "QuestionToolsApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "QuestionTools", targets: ["QuestionToolsApp"])
    ],
    targets: [
        .target(
            name: "QuestionToolsCoreFFI",
            path: "Sources/QuestionToolsCoreFFI",
            publicHeadersPath: "include"
        ),
        .target(
            name: "QuestionToolsCore",
            dependencies: ["QuestionToolsCoreFFI"],
            path: "Sources/QuestionToolsCore",
            linkerSettings: [
                .unsafeFlags(["-L", rustLibDir, "-lquestion_tools_core"])
            ]
        ),
        .target(
            name: "QuestionToolsKit",
            dependencies: ["QuestionToolsCore"],
            path: "Sources/QuestionToolsKit"
        ),
        .executableTarget(
            name: "QuestionToolsApp",
            dependencies: ["QuestionToolsCore", "QuestionToolsKit"],
            path: "Sources/QuestionToolsApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("Security"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .testTarget(
            name: "QuestionToolsCoreTests",
            dependencies: ["QuestionToolsCore", "QuestionToolsKit"],
            path: "Tests/QuestionToolsCoreTests"
        )
    ]
)
