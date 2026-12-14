// swift-tools-version:5.3
import PackageDescription

let package = Package(
    name: "MapLibre Native",
    products: [
        .library(
            name: "MapLibre",
            targets: ["MapLibre"])
    ],
    dependencies: [
    ],
    targets: [
        .binaryTarget(
            name: "MapLibre",
            url: "https://github.com/jkqq147-team/maplibre-gl-native-distribution/releases/download/7.1.0-dh.2/MapLibre.dynamic.xcframework.zip",
            checksum: "904f3fb2ce5efc7b1d801dc5489ac4bce05658c83ecec84a1a160573c02551e4")
    ]
)
