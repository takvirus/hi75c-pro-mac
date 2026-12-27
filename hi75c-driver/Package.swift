// swift-tools-version: 6.2
import PackageDescription

// libusb comes from Homebrew; no pkg-config needed.
let usbHeaders: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-I/opt/homebrew/include"])]
let usbLibrary: [LinkerSetting] = [.unsafeFlags(["-L/opt/homebrew/lib"])]

let package = Package(
    name: "hi75c-driver",
    platforms: [.macOS(.v26)], // same minimum as the Homebrew libusb build
    products: [
        .library(name: "Hi75Core", targets: ["Hi75Core"]),
        .executable(name: "hi75ctl", targets: ["hi75ctl"]),
        .executable(name: "Hi75App", targets: ["Hi75App"]),
    ],
    targets: [
        .systemLibrary(name: "CLibUSB"),
        .target(name: "Hi75Core"),
        .target(
            name: "Hi75USB",
            dependencies: ["CLibUSB", "Hi75Core"],
            swiftSettings: usbHeaders,
            linkerSettings: usbLibrary
        ),
        .executableTarget(
            name: "hi75ctl",
            dependencies: ["Hi75Core", "Hi75USB"],
            swiftSettings: usbHeaders
        ),
        // The decisions the app makes, without AppKit, WebKit or USB, so they can be tested.
        .target(name: "Hi75AppSupport", dependencies: ["Hi75Core"]),
        // Scripts/make-app.sh turns this into "Hi75C Pro.app".
        .executableTarget(
            name: "Hi75App",
            dependencies: ["Hi75Core", "Hi75USB", "Hi75AppSupport"],
            swiftSettings: usbHeaders
        ),
        .testTarget(name: "Hi75CoreTests", dependencies: ["Hi75Core", "Hi75AppSupport"]),
    ]
)
