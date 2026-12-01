# maplibre-gl-native-distribution (DingHai)

Built from `maplibre/maplibre-native` tag `ios-v7.1.0` with `patches/mlnmapview-zero-wakeup.patch`:
- Pauses `CADisplayLink` when `!needsDisplayRefresh && pendingCompletionBlocks.count == 0`, waking immediately on `setNeedsRerender` or `scheduleTransitionCompletion:`.
- Tracks foreground/background suspension via `UIApplication` lifecycle notifications instead of querying `[UIApplication sharedApplication].applicationState` every frame.
- Includes `ios-arm64` and `ios-arm64_x86_64-simulator` slices with matching `.dSYM` bundles.
