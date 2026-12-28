// swift-tools-version: 6.2
import PackageDescription

var targets: [Target] = [
    .target(name: "TijeraCore"),
    .testTarget(name: "TijeraCoreTests", dependencies: ["TijeraCore"]),
]

// La lógica pura también se prueba en Linux; lo demás necesita macOS.
#if os(macOS)
targets += [
    .target(name: "TijeraMedia", dependencies: ["TijeraCore", .product(name: "FluidAudio", package: "FluidAudio")]),
    .testTarget(name: "TijeraMediaTests", dependencies: ["TijeraMedia", "TijeraCore"]),
    .executableTarget(name: "TijeraApp", dependencies: ["TijeraCore", "TijeraMedia"], resources: [.process("Resources")]),
    .testTarget(name: "TijeraAppTests", dependencies: ["TijeraApp", "TijeraMedia", "TijeraCore"]),
]
#endif

// Reconoce quién habla. Solo se compila esa parte. Con versión exacta: un cambio suyo no entra sin probarlo.
var dependencies: [Package.Dependency] = []
#if os(macOS)
dependencies = [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["Diarizer"])]
#endif

let package = Package(
    name: "Tijera",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    dependencies: dependencies,
    targets: targets
)
