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
            url: "https://github.com/jkqq147-team/maplibre-gl-native-distribution/releases/download/7.1.0-dh.1/MapLibre.dynamic.xcframework.zip",
            checksum: "a3d0a91b3a2cb74733df180ebe8ab5f30e1e7541abd0cf634935275cbd026651")
    ]
)
