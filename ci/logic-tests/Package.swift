// swift-tools-version:5.9
// Linux/macOS helper that runs ONLY the pure-logic unit tests (no SwiftUI, SwiftData or CoreLocation).
// It reuses the real files through symlinks, so nothing is copied:
//   Sources/GhostLane       -> ../../GhostLane/Logic
//   Tests/GhostLaneTests    -> ../../GhostLaneTests
// Run:  cd ci/logic-tests && swift test
import PackageDescription

let package = Package(
    name: "GhostLaneLogic",
    targets: [
        .target(name: "GhostLane", path: "Sources/GhostLane"),
        .testTarget(name: "GhostLaneTests", dependencies: ["GhostLane"], path: "Tests/GhostLaneTests"),
    ]
)
