// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "PurityWatch", platforms: [.macOS(.v15)],
    products: [.library(name: "PurityCore", targets: ["PurityCore"]),
               .executable(name: "purity-check", targets: ["PurityCheck"])],
    targets: [.target(name: "PurityCore"), .target(name: "PurityStatus", path: "Shared"), .target(name: "PurityLock"),
              .executableTarget(name: "PurityCheck", dependencies: ["PurityCore"]),
              .testTarget(name: "PurityStatusTests", dependencies: ["PurityStatus", "PurityCore"]),
              .testTarget(name: "PurityCoreTests", dependencies: ["PurityCore"]),
              .testTarget(name: "PurityLockTests", dependencies: ["PurityLock"])])
