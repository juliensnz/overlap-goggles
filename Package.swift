// swift-tools-version:6.0
// GoggleOSD: a lap-time OSD and virtual-screen experiments for rooted DJI Goggles 3, sent from a Mac to tinkerglass's
// `pcdisplay_bridge` (eyepiece bridge protocol v4). `goggle-osd fake-bridge` stands in for the goggles.
import PackageDescription

let package = Package(
    name: "GoggleOSD",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "GoggleOSD", targets: ["GoggleOSD"]),
        .executable(name: "goggle-osd", targets: ["goggle-osd"]),
        .executable(name: "GoggleRoom", targets: ["GoggleRoom"]),
    ],
    targets: [
        // libusb for the bridge's USB bulk transport (brew install libusb)
        .systemLibrary(name: "CLibUSB", pkgConfig: "libusb-1.0", providers: [.brew(["libusb"])]),
        .target(name: "GoggleOSD", dependencies: ["CLibUSB"]),
        .executableTarget(name: "goggle-osd", dependencies: ["GoggleOSD"]),
        // The room manager app (SwiftUI): pick the Mac windows shown around you in the goggles. scripts/room-app.sh bundles it.
        .executableTarget(name: "GoggleRoom", dependencies: ["GoggleOSD"]),
        .testTarget(name: "GoggleOSDTests", dependencies: ["GoggleOSD"]),
    ],
    swiftLanguageModes: [.v5]
)
