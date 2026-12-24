// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PautasCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "PautasCore", targets: ["PautasCore"])],
    targets: [
        .target(name: "PautasCore", resources: [.copy("Resources/symbols.bin"), .copy("Resources/chords.bin")]),
        .testTarget(name: "PautasCoreTests", dependencies: ["PautasCore"], resources: [.copy("Resources/letras-nist.json")]),
    ]
)
