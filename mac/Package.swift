// swift-tools-version: 6.2
import PackageDescription

var targets: [Target] = [
    .target(name: "TijeraCore"),
    .testTarget(name: "TijeraCoreTests", dependencies: ["TijeraCore"]),
]

// La lógica pura también se prueba en Linux; lo demás necesita macOS.
#if os(macOS)
targets += [
    .target(name: "TijeraMedia", dependencies: ["TijeraCore"]),
    .testTarget(name: "TijeraMediaTests", dependencies: ["TijeraMedia", "TijeraCore"]),
    .executableTarget(name: "TijeraApp", dependencies: ["TijeraCore", "TijeraMedia"], resources: [.process("Resources")]),
    .testTarget(name: "TijeraAppTests", dependencies: ["TijeraApp", "TijeraMedia", "TijeraCore"]),
]
#endif

let package = Package(
    name: "Tijera",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    targets: targets
)
