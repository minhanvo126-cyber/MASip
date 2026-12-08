// swift-tools-version: 5.9
import Foundation
import PackageDescription

let env = ProcessInfo.processInfo.environment
let useRealPJSIP = env["MASIP_USE_REAL_PJSIP"] == "1"
let pjsipPrefix = env["MASIP_PJSIP_PREFIX"] ?? ".build-deps/install/arm64"

var cpjCSettings: [CSetting] = []
var cpjLinkerSettings: [LinkerSetting] = []

if useRealPJSIP {
    cpjCSettings = [
        .define("MASIP_REAL_PJSIP"),
        .define("PJ_AUTOCONF", to: "1"),
        .unsafeFlags(["-I\(pjsipPrefix)/include"])
    ]
    cpjLinkerSettings = [
        .unsafeFlags(["-L\(pjsipPrefix)/lib", "-lmasip_pjsip", "-lc++", "-lz", "-lsqlite3"])
    ]
}

let package = Package(
    name: "MASip",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "MASipCore",
            targets: ["MASipCore"]
        ),
        .executable(
            name: "MASipApp",
            targets: ["MASipApp"]
        )
    ],
    targets: [
        .target(
            name: "CPjBridge",
            path: "Sources/CPjBridge",
            publicHeadersPath: "include",
            cSettings: cpjCSettings,
            linkerSettings: cpjLinkerSettings
        ),
        .target(
            name: "MASipCore",
            dependencies: ["CPjBridge"],
            path: "Sources/MASipCore",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AudioUnit"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Security"),
                .linkedFramework("Network"),
                .linkedFramework("AppKit"),
                .linkedFramework("Contacts"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "MASipApp",
            dependencies: ["MASipCore"],
            path: "Sources/MASipApp",
            exclude: []
        ),
        .testTarget(
            name: "MASipCoreTests",
            dependencies: ["MASipCore"],
            path: "Tests/MASipCoreTests"
        )
    ]
)
