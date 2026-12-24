// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Amana",
    platforms: [.macOS(.v14)],
    targets: [
        // Le coffre : chiffrement, données, règles. Aucune interface.
        .target(name: "AmanaCore"),
        .executableTarget(name: "Amana", dependencies: ["AmanaCore"]),
        // Le relais que Chrome lance pour parler à l'app.
        .executableTarget(name: "AmanaHost", dependencies: ["AmanaCore"]),
        // Crée un coffre rempli de données fictives, pour les essais et les captures.
        .executableTarget(name: "AmanaDemo", dependencies: ["AmanaCore"]),
        .testTarget(name: "AmanaTests", dependencies: ["Amana", "AmanaCore"]),
        .testTarget(name: "AmanaCoreTests", dependencies: ["AmanaCore"]),
    ],
    swiftLanguageModes: [.v5]
)
