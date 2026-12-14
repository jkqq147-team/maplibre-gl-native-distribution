# MapLibre Native 7.1.0-dh.2 (DingHai)

Built from `maplibre/maplibre-native` tag `ios-v7.1.0` (`73bf38e49e6edd389d4167a4f198b41a92432634`). All slices use the same `patches/mlnmapview-zero-wakeup.patch` as `7.1.0-dh.1`:
- Pauses `CADisplayLink` when `!needsDisplayRefresh && pendingCompletionBlocks.count == 0`, waking immediately on `setNeedsRerender` or `scheduleTransitionCompletion:`.
- Tracks foreground/background suspension via `UIApplication` lifecycle notifications instead of querying `[UIApplication sharedApplication].applicationState` every frame.

`MapLibre.dynamic.xcframework.zip` includes three dynamic frameworks, each with matching dSYMs:

| Slice | Minimum |
| --- | --- |
| `ios-arm64` | iOS 15.5 |
| `ios-arm64_x86_64-simulator` | iOS Simulator 15.5 |
| `ios-arm64_x86_64-maccatalyst` | Mac Catalyst 15.5 (macOS 12.4) |

The iOS slices use upstream's `MapLibre.dynamic` Bazel target and release flags (Metal, no plugins). Only after staging those slices does the script apply two Catalyst changes:

- `patches/maccatalyst.patch` adds an x86_64-only variant of the same target and forward-declares `EAGLContext` under `TARGET_OS_MACCATALYST`. Catalyst lacks OpenGL ES; the deprecated `context` properties remain declared but Metal does not use them.
- `patches/maccatalyst-apple-support.patch` retargets apple_support 2.9.1's iOS configurations to `<arch>-apple-ios15.5-macabi` against the macOS SDK's iOSSupport overlay. The script combines both architectures in a versioned framework and recompiles the asset catalog for Catalyst.

## Building

Use a Mac with full Xcode selected (dh.2: Apple Silicon, Xcode 27.1, Bazel 8.6.0). The script downloads Bazelisk on Apple Silicon if it is not already installed. Use a dedicated scratch directory with at least 35 GiB free before each build.

```sh
WORK_DIR=/tmp/mln-dh2 JOBS=4 scripts/build-xcframework.sh dist/7.1.0-dh.2
swift package compute-checksum dist/7.1.0-dh.2/MapLibre.dynamic.xcframework.zip
```

The script checks Mach-O platforms, patch selectors and binary/dSYM UUIDs, prints the framework hashes and writes the zip and `.zip.checksum` to the output directory. Keep both before removing `WORK_DIR`. Publish the exact zip whose checksum is in `Package.swift`: rebuilding can change UUIDs and signatures even with the same sources.

To move to a new upstream release, update `UPSTREAM_TAG` and `UPSTREAM_COMMIT` in the script (and `APPLE_SUPPORT_*` if upstream resolves another apple_support), rebase the patches, rerun it, and point `Package.swift` at the new release asset with the printed checksum.
