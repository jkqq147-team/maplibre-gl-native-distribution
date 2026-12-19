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
            url: "https://github.com/jkqq147-team/maplibre-gl-native-distribution/releases/download/7.1.0-dh.3/MapLibre.dynamic.xcframework.zip",
            checksum: "7f54121ab1bbe14667cc509c8efa86c17ed46397380080c8100ce9209e4565e0")
    ]
)
