// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Photo2plan",
    defaultLocalization: "fr",
    platforms: [
        .macOS("15.0")
    ],
    products: [
        .library(name: "HullGeometry", targets: ["HullGeometry"]),
        .library(name: "MeshKit", targets: ["MeshKit"]),
        .library(name: "Fairing", targets: ["Fairing"]),
        .library(name: "Capture", targets: ["Capture"]),
        .library(name: "Photogrammetry", targets: ["Photogrammetry"]),
        .library(name: "Export", targets: ["Export"]),
        .library(name: "BoatLibrary", targets: ["BoatLibrary"]),
        .library(name: "BoatLibraryUI", targets: ["BoatLibraryUI"]),
        .executable(name: "Photo2plan", targets: ["PhototoplanApp"]),
        .executable(name: "LePort", targets: ["BaseDeBateauxApp"])
    ],
    targets: [
        .target(name: "HullGeometry"),
        .target(name: "MeshKit", dependencies: ["HullGeometry"]),
        .target(name: "Fairing", dependencies: ["HullGeometry"]),
        .target(name: "Capture"),
        .target(name: "Photogrammetry", dependencies: ["HullGeometry"]),
        .target(name: "Export", dependencies: ["HullGeometry", "Fairing"]),
        .target(name: "BoatLibrary"),
        .target(name: "BoatLibraryUI", dependencies: ["BoatLibrary"]),
        .executableTarget(
            name: "BaseDeBateauxApp",
            dependencies: ["BoatLibraryUI"]
        ),
        .executableTarget(
            name: "PhototoplanApp",
            dependencies: ["HullGeometry", "MeshKit", "Fairing", "Capture", "Photogrammetry", "Export", "BoatLibrary", "BoatLibraryUI"]
        ),
        .testTarget(name: "HullGeometryTests", dependencies: ["HullGeometry"]),
        .testTarget(name: "MeshKitTests", dependencies: ["MeshKit", "HullGeometry"]),
        .testTarget(name: "FairingTests", dependencies: ["Fairing", "HullGeometry"]),
        .testTarget(name: "PhotogrammetryTests", dependencies: ["Photogrammetry"]),
        .testTarget(name: "ExportTests", dependencies: ["Export", "HullGeometry"]),
        .testTarget(name: "BoatLibraryTests", dependencies: ["BoatLibrary"]),
        .testTarget(name: "BoatLibraryUITests", dependencies: ["BoatLibrary", "BoatLibraryUI"]),
    ]
)
