// swift-tools-version: 6.2
import PackageDescription

let package = Package(name: "speakers", platforms: [.macOS("26.0")],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7", traits: ["Diarizer"])],
    targets: [.executableTarget(name: "speakers", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")], swiftSettings: [.swiftLanguageMode(.v5)])])
