# MapLibre Native 7.1.0-dh.3 (DingHai)

Built from `maplibre/maplibre-native` tag `ios-v7.1.0` (`73bf38e49e6edd389d4167a4f198b41a92432634`). All slices apply two patches, in order:

1. `patches/mlnmapview-zero-wakeup.patch` retains the dh.1/dh.2 lifecycle behavior. It pauses `CADisplayLink` when `!needsDisplayRefresh && pendingCompletionBlocks.count == 0`, wakes on `setNeedsRerender` or `scheduleTransitionCompletion:`, and tracks suspension via `UIApplication` notifications.
2. `patches/metal-prepared-scene.patch` separates map preparation from Metal submission for custom layer redraws. The orchestrator keeps its uploaded layer groups. A single record holds the weak update identity, render parameters, attachment configuration and visible custom layer indices, not a screenshot, render tree or tile pointers.

## When preparation can be reused

`MLNCustomStyleLayer.setNeedsDisplay()` can request another draw of the **same live** `UpdateParameters` object. `Map::Impl::onUpdate()` (including `triggerRepaint()`) creates a new object even at the same camera. A new input always goes through full preparation. With placement transitions disabled, successive placements must still agree on visibility, opacity, variable offsets and writing modes before reuse.

Reuse requires a fully loaded, stationary continuous map, a private context, a visible custom layer and no ongoing transition, crossfade, pending changes or image requests. Debug, rendered-feature capture and auxiliary render targets use normal preparation. Tile, glyph, missing-image and feature-state changes, memory pressure, data clearing, render errors or an incompatible drawable invalidate reuse. Every frame still binds its own command buffer, calls custom `preRender`, draws all layer groups in order with the usual clipping, depth and stencil passes, and presents. This does not reduce the number of draws or accelerate moving-camera placement.

## Distribution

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

Use a Mac with full Xcode selected (dh.3: Apple Silicon, Xcode 27.1, Bazel 8.6.0). The script downloads Bazelisk on Apple Silicon if it is not already installed. Use a dedicated scratch directory with at least 35 GiB free before each build.

```sh
WORK_DIR=/tmp/mln-dh3 JOBS=4 scripts/build-xcframework.sh dist/7.1.0-dh.3
swift package compute-checksum dist/7.1.0-dh.3/MapLibre.dynamic.xcframework.zip
```

The script checks slice metadata, Mach-O platforms, zero-wakeup selectors and binary/dSYM UUIDs. It also checks each matching dSYM for the prepared-scene and placement functions. This verifies inclusion, not runtime hit rate. Keep the zip and `.zip.checksum` before removing `WORK_DIR`. Publish the exact zip whose checksum is in `Package.swift`: rebuilding can change UUIDs and signatures even with the same sources.

## Native Metal benchmark

Use a **separate** clean upstream checkout at the pinned commit with the same submodules as the build script. On a Metal-capable Mac with Bazelisk, start in this distribution repository and set `NATIVE` to that checkout. `metal-redraw-lab.patch` adds only experimental targets; never apply it in the release checkout.

```sh
patches="$PWD/patches"
cd "$NATIVE"
git apply "$patches/mlnmapview-zero-wakeup.patch" "$patches/metal-redraw-lab.patch"
build_redraw() {
  bazelisk build -c opt --jobs=3 --//:renderer=metal --//:plugins=false \
    --//platform/macos:macos_loop=cfrunloop //render-test:redraw
}
build_redraw && cp bazel-bin/render-test/redraw ./redraw-before
git apply "$patches/metal-prepared-scene.patch"
build_redraw && cp bazel-bin/render-test/redraw ./redraw-after
./redraw-before
./redraw-after
```

The baseline should print 120 placements and fail specifically at `settled redraw must not redo placement`. The candidate should report zero and exit successfully. Alternate runs on an otherwise idle host. Compare encoding p50/p95, buffer updates and wall time at unchanged draws per frame. The test uses real headless Metal rendering, two custom hosts and a 512×512 symbol scene. It checks pixels, queries, callback order, resource changes and invalidation. It is not a proxy for application CPU or power: measure fixed-view overlays, movement, loading, idle and background behavior separately.

## Porting

Update the pinned upstream tag and commit (and `APPLE_SUPPORT_*` if resolution changes). Recheck snapshot immutability, placement feedback, asynchronous invalidations, buffer ownership, command-buffer binding before `preRender`, and whether every non-custom Metal layer still draws through retained groups. Revisit eligibility before enabling new per-frame layer work. Rebase the release and laboratory patches, repeat the native and application comparisons, verify all slice markers and UUIDs, then update `Package.swift` with the exact release URL and checksum.
