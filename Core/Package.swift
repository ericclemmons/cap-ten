// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "CapCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CapCore", targets: ["CapCore"])],
    targets: [
        .target(name: "CapCore"),
        .testTarget(name: "CapCoreTests", dependencies: ["CapCore"], exclude: ["auth-vectors.txt"]),
    ]
)
