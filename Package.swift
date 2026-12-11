// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AirPodsSkiTracker",
    platforms: [.iOS(.v17)],
    products: [
        // xtool builds exactly one library product into the iOS app.
        .library(name: "AirPodsSkiTracker", targets: ["AirPodsSkiTracker"])
    ],
    targets: [
        .target(
            name: "AirPodsSkiTracker",
            path: "AirPodsSkiTracker",
            exclude: ["Info.plist", "Assets.xcassets"]
        )
    ]
)
