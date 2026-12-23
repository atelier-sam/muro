// swift-tools-version: 6.3
// Muro — tableau de bord mural natif pour macOS : le cœur, ses plugins et son application.
//
// Ce paquet est le futur dépôt public. Aujourd'hui ses sources sont des LIENS vers `../Sources` : l'application privée de
// l'atelier dépend déjà du paquet, comme elle dépendra du dépôt, et le compilateur refuse tout ce qui franchirait la frontière
// dans le mauvais sens. L'export copiera les vrais fichiers aux mêmes chemins.
import Foundation
import PackageDescription

// Les épreuves sont dans le dépôt public seulement : ici, celles de la racine lient aussi les modules de l'atelier.
let aSesEpreuves = FileManager.default.fileExists(atPath: Context.packageDirectory + "/Tests")

let package = Package(
    name: "Muro",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Muro", targets: ["MuroApp"]),
        // Pour une application qui ajoute ses propres unités au mur.
        .library(name: "MuroCore", targets: ["MonitorEngine"]),
        .library(name: "MuroUI", targets: ["AtelierDashboard"]),
    ],
    dependencies: [
        // Lecteur YAML pur Swift : `services.yaml`, la liste des services surveillés.
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
        // Les mises à jour de l'application publiée ; `MuroApp` seul s'en sert.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.1"),
    ],
    targets: [
        // Le moteur : sondes, alertes, plugins, versions. Aucune interface.
        .target(name: "MonitorEngine", dependencies: [.product(name: "Yams", package: "Yams")]),
        // Le mur, ses Réglages et ses unités publiques.
        .target(name: "AtelierDashboard", dependencies: ["MonitorEngine"], resources: [.process("Resources")]),
        // L'application : son identité et la liste de ses unités.
        .executableTarget(name: "MuroApp",
                          dependencies: ["AtelierDashboard", "MonitorEngine", .product(name: "Sparkle", package: "Sparkle")],
                          // Lus par `Scripts/dev-build.sh` pour l'Info.plist, jamais par le code.
                          exclude: ["AppIcon.icns", "AppIcon.svg", "cle-publique-sparkle.txt", "flux-sparkle.txt"]),
    ] + (aSesEpreuves ? [
        .testTarget(name: "MonitorEngineTests", dependencies: ["MonitorEngine", .product(name: "Yams", package: "Yams")]),
        .testTarget(name: "AtelierDashboardTests", dependencies: ["AtelierDashboard", "MonitorEngine", "MuroApp"]),
    ] : []),
    swiftLanguageModes: [.v6]
)
