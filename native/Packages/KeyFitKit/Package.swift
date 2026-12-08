// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KeyFitKit",
    platforms: [.iOS(.v26), .macOS(.v26), .visionOS(.v26)],
    products: [.library(name: "KeyFitKit", targets: ["KeyFitKit"])],
    targets: [
        .target(name: "KeyFitKit"),
        .testTarget(name: "KeyFitKitTests", dependencies: ["KeyFitKit"]),
    ]
)
