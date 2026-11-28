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
            url: "https://github.com/jkqq147-team/maplibre-gl-native-distribution/releases/download/7.0.0-dh.1/MapLibre.dynamic.xcframework.zip",
            checksum: "f06a83a78f32b2f33accb848083f7698b13c4ce6d1ab3b1af847f271bf5f40bd")
    ]
)
