// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Rewarp",
    platforms: [.macOS(.v14)],
    targets: [
        // Everything that touches a file. No UI, so all of it is tested without a screen.
        .target(name: "RewarpCore", dependencies: ["CWebP"]),
        // libwebp, built by scripts/build-vendor.sh. macOS reads WebP but can't write it.
        .target(name: "CWebP", cSettings: [.unsafeFlags(["-I\(Context.packageDirectory)/Vendor/webp/include"])],
                linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/Vendor/webp/lib"]), .linkedLibrary("webpmux"), .linkedLibrary("webp"), .linkedLibrary("sharpyuv")]),
        .executableTarget(name: "Rewarp", dependencies: ["RewarpCore"]),
        // Dev tool: runs the engine on a folder and prints what it does.
        .executableTarget(name: "rewarp-cli", dependencies: ["RewarpCore"]),
        .testTarget(name: "RewarpTests", dependencies: ["RewarpCore"], resources: [.copy("Files")]),
    ],
    swiftLanguageModes: [.v5]
)
