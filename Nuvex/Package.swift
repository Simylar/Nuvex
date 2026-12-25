// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Nuvex",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Versión exacta: una actualización de Sparkle se revisa antes de adoptarla.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        // Protocolo y socket de control, compartidos por la app y el comando nuvex.
        .target(
            name: "NuvexControl",
            path: "Sources/NuvexControl",
            linkerSettings: [.linkedLibrary("bsm")]
        ),
        .executableTarget(
            name: "Nuvex",
            dependencies: ["NuvexControl", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Nuvex"
        ),
        .executableTarget(
            name: "nuvex-cli",
            dependencies: ["NuvexControl"],
            path: "Sources/nuvex-cli"
        ),
        // Configuración y puente con el ayudante, que usa nuvexctl.sh.
        .executableTarget(name: "nuvex-config", path: "Sources/nuvex-config")
    ]
)
