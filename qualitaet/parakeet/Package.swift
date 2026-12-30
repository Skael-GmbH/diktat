// swift-tools-version: 6.0
import PackageDescription

let package = Package(name: "parakeet", platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")],
    targets: [.executableTarget(name: "parakeet", dependencies: ["FluidAudio"])])
