#!/usr/bin/env bash
# Builds MapLibre.dynamic.xcframework.zip for this distribution.
#
# Source: upstream maplibre/maplibre-native $UPSTREAM_TAG
#         + patches/mlnmapview-zero-wakeup.patch   (every slice)
#         + patches/metal-prepared-scene.patch     (every slice)
#         + patches/maccatalyst.patch              (Mac Catalyst slice only)
# Toolchain: the apple_support module upstream's MODULE.bazel resolves
#         + patches/maccatalyst-apple-support.patch (Mac Catalyst slice only)
#
# Slices:
#   ios-arm64, ios-arm64_x86_64-simulator
#     Upstream's //platform/ios:MapLibre.dynamic with the flags of upstream's
#     .github/workflows/ios-release.yml.
#   ios-arm64_x86_64-maccatalyst
#     rules_apple cannot target Mac Catalyst, so the same //platform:ios-sdk-dynamic
#     graph and flags are built once per architecture for the iOS platform with the
#     toolchain's compilation and linking retargeted to <arch>-apple-ios<min>-macabi
#     against the macOS SDK, then packaged as a versioned macOS framework bundle.
#
# Usage: scripts/build-xcframework.sh [OUTPUT_DIR]
#   WORK_DIR     dedicated scratch checkout, Bazel output root and caches
#                (default /tmp/maplibre-native-dh)
#   OUTPUT_DIR   receives MapLibre.dynamic.xcframework.zip and its .checksum
#                (default $WORK_DIR/out)
#   JOBS         Bazel and submodule parallelism (default 4)
set -euo pipefail
export LC_ALL=C

UPSTREAM_REPO=https://github.com/maplibre/maplibre-native.git
UPSTREAM_TAG=ios-v7.1.0
UPSTREAM_COMMIT=73bf38e49e6edd389d4167a4f198b41a92432634
BAZELISK_VERSION=v1.31.0
BAZELISK_SHA256=c3e737c6728970d967a9b0a06d1314fe1b829224f13ffc2360b9b97dae8db0d8 # darwin-arm64
APPLE_SUPPORT_VERSION=2.9.1 # the version upstream MODULE.bazel resolves
APPLE_SUPPORT_SHA256=3d9b4a73fd3d58dd3303e8cd95497dc705407aacdd415faaf60b22de850a75c6

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK_DIR=${WORK_DIR:-/tmp/maplibre-native-dh}
OUTPUT_DIR=${1:-$WORK_DIR/out}
MIN_FREE_GB=35
JOBS=${JOBS:-4}
ZIP_NAME=MapLibre.dynamic.xcframework.zip
COMMON_PATCHES=(mlnmapview-zero-wakeup metal-prepared-scene)
# Check both patches in every architecture. The C++ symbols are private to the framework.
PATCH_SELECTORS_PRESENT=(canRenderWithDisplayLink applicationSuspendedRendering setApplicationSuspendedRendering:)
PATCH_SELECTORS_ABSENT=(isDisplayLinkActive)
PATCH_FUNCTIONS=('mln::RenderOrchestrator::rememberScene(' 'mln::Placement::hasSettled() const')

log() { printf '==> %s\n' "$*" >&2; }
die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

mkdir -p "$WORK_DIR"
WORK_DIR=$(cd "$WORK_DIR" && pwd)
SRC=$WORK_DIR/src
STAGE=$(mktemp -d "$WORK_DIR/stage.XXXXXXXX")
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR=$(cd "$OUTPUT_DIR" && pwd)

# --- tools -------------------------------------------------------------------

find_bazelisk() {
	if command -v bazelisk >/dev/null; then
		command -v bazelisk
		return
	fi
	local bin=$WORK_DIR/bin/bazelisk
	if [[ ! -x $bin ]]; then
		[[ $(uname -m) == arm64 ]] || die "install bazelisk; the pinned download is darwin-arm64 only"
		mkdir -p "$WORK_DIR/bin"
		curl -fsSL -o "$bin.tmp" \
			"https://github.com/bazelbuild/bazelisk/releases/download/$BAZELISK_VERSION/bazelisk-darwin-arm64"
		mv "$bin.tmp" "$bin"
	fi
	echo "$BAZELISK_SHA256  $bin" | shasum -a 256 -c - >/dev/null || die "bazelisk checksum mismatch"
	chmod +x "$bin"
	echo "$bin"
}

BAZELISK=$(find_bazelisk)
bazel() {
	(cd "$SRC" && BAZELISK_HOME=$WORK_DIR/bazelisk "$BAZELISK" --batch --output_user_root="$WORK_DIR/bazel-root" "$@")
}

# Bazel output directories (bazel-out/<config>) of slices that are already staged.
COMPLETED_OUTPUT_DIRS=()
bazel_output_dirs() {
	local out
	[[ -d $SRC/bazel-out ]] || return 0
	out=$(cd "$SRC/bazel-out" && pwd -P)
	[[ $out == "$(cd "$WORK_DIR/bazel-root" && pwd -P)"/*/execroot/_main/bazel-out ]] ||
		die "unexpected Bazel output path: $out"
	find "$out" -mindepth 1 -maxdepth 1 -type d -name 'ios_*-opt-*' ! -name '*-exec*' | sort
}

free_gb() { df -g "$WORK_DIR" | awk 'NR == 2 { print $4 }'; }

# Stop before a slice build when the disk is low; free the intermediates of slices that
# are already staged first.
ensure_free_space() {
	df -h / "$WORK_DIR" >&2
	if (($(free_gb) >= MIN_FREE_GB)); then
		return
	fi
	if ((${#COMPLETED_OUTPUT_DIRS[@]})); then
		log "below ${MIN_FREE_GB}G free: removing intermediates of staged slices"
		chmod -R u+w "${COMPLETED_OUTPUT_DIRS[@]}"
		rm -rf "${COMPLETED_OUTPUT_DIRS[@]}"
		COMPLETED_OUTPUT_DIRS=()
		df -h / "$WORK_DIR" >&2
	fi
	(($(free_gb) >= MIN_FREE_GB)) || die "less than ${MIN_FREE_GB}G free on $WORK_DIR's volume"
}

# Stage the upstream output before allowing its intermediates to be removed.
build_slice() {
	local target=$1 dest=$2 before after dir
	shift 2
	ensure_free_space
	before=$(bazel_output_dirs)
	bazel build "${BAZEL_FLAGS[@]}" "$@" "//platform/ios:$target"
	unzip -q "$SRC/bazel-bin/platform/ios/$target.xcframework.zip" -d "$dest"
	after=$(bazel_output_dirs)
	while IFS= read -r dir; do
		if [[ -n $dir ]]; then COMPLETED_OUTPUT_DIRS+=("$dir"); fi
	done < <(comm -13 <(echo "$before") <(echo "$after"))
}

# --- source --------------------------------------------------------------------

if [[ ! -d $SRC/.git ]]; then
	log "cloning $UPSTREAM_TAG"
	git clone --quiet --depth 1 --branch "$UPSTREAM_TAG" "$UPSTREAM_REPO" "$SRC"
fi
[[ $(git -C "$SRC" rev-parse HEAD) == "$UPSTREAM_COMMIT" ]] ||
	die "$SRC is not $UPSTREAM_TAG ($UPSTREAM_COMMIT)"
# A previous run may have left release patches applied. Never reset an
# existing checkout or silently include unrelated changes in the release.
for patch in maccatalyst "${COMMON_PATCHES[@]}"; do
	if git -C "$SRC" apply -R --check "$REPO_ROOT/patches/$patch.patch" 2>/dev/null; then
		git -C "$SRC" apply -R "$REPO_ROOT/patches/$patch.patch"
	fi
done
changes=$(git -C "$SRC" status --porcelain)
[[ -z $changes ]] || die "use a clean scratch checkout in $SRC"
# Everything the iOS release workflow checks out except the Windows vcpkg tree and the docs theme.
git -C "$SRC" config -f .gitmodules --get-regexp '^submodule\..*\.path$' |
	awk '$2 != "platform/windows/vendor/vcpkg" && $2 != "docs/doxygen/doxygen-awesome-css" { print $2 }' |
	xargs git -C "$SRC" submodule update --quiet --init --recursive --depth 1 --jobs "$JOBS" --
for patch in "${COMMON_PATCHES[@]}"; do
	git -C "$SRC" apply "$REPO_ROOT/patches/$patch.patch"
done

VERSION=$(cat "$SRC/platform/ios/VERSION")
MIN_IOS=$(sed -n 's/.*minimum_os_versions = {"ios": "\([0-9.]*\)"}.*/\1/p' "$SRC/platform/ios/BUILD.bazel" | sort -u)
[[ $MIN_IOS =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "cannot read one iOS minimum version from platform/ios/BUILD.bazel"

# Flags of the MapLibre.dynamic job in upstream's .github/workflows/ios-release.yml.
BAZEL_FLAGS=(
	--repository_cache="$WORK_DIR/repository-cache"
	--jobs="$JOBS"
	--compilation_mode=opt
	--//:renderer=metal
	--//:plugins=false
	"--features=dead_strip,thin_lto"
	--objc_enable_binary_stripping
	--apple_generate_dsym
	--embed_label="maplibre_ios_$VERSION"
)

# --- iOS device and simulator ----------------------------------------------------

log "building ios-arm64 and ios-arm64_x86_64-simulator"
build_slice MapLibre.dynamic "$STAGE/ios"

# --- Mac Catalyst ------------------------------------------------------------------

git -C "$SRC" apply "$REPO_ROOT/patches/maccatalyst.patch"
MAC_SDK=$(xcrun --sdk macosx --show-sdk-path)
MAC_SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
MAC_SDK_BUILD=$(xcrun --sdk macosx --show-sdk-build-version)
LS_MINIMUM=$(plutil -extract "VersionMap.iOSMac_macOS.${MIN_IOS//./\\.}" raw -o - "$MAC_SDK/SDKSettings.json") ||
	die "no macOS version for Mac Catalyst $MIN_IOS in $MAC_SDK/SDKSettings.json"

# apple_support's iOS toolchain hard-codes the iOS target triple and SDK search paths.
# patches/maccatalyst-apple-support.patch adds --@apple_support//toolchain:maccatalyst,
# which swaps them for <arch>-apple-ios<min>-macabi, the macOS SDK and its iOSSupport
# overlay in iOS configurations and drops the simulator-only Objective-C flags, so both
# architectures compile alike. The patched copy replaces the version upstream resolves.
resolution=$(bazel mod explain --repository_cache="$WORK_DIR/repository-cache" apple_support)
[[ $resolution == *"apple_support@$APPLE_SUPPORT_VERSION "* ]] ||
	die "upstream no longer resolves apple_support $APPLE_SUPPORT_VERSION"
APPLE_SUPPORT=$STAGE/apple_support-maccatalyst
curl -fsSL -o "$APPLE_SUPPORT.tar.gz" \
	"https://github.com/bazelbuild/apple_support/releases/download/$APPLE_SUPPORT_VERSION/apple_support.$APPLE_SUPPORT_VERSION.tar.gz"
echo "$APPLE_SUPPORT_SHA256  $APPLE_SUPPORT.tar.gz" | shasum -a 256 -c - >/dev/null || die "apple_support checksum mismatch"
mkdir "$APPLE_SUPPORT"
tar -xzf "$APPLE_SUPPORT.tar.gz" -C "$APPLE_SUPPORT"
patch -s -p1 -d "$APPLE_SUPPORT" <"$REPO_ROOT/patches/maccatalyst-apple-support.patch"

for arch in arm64 x86_64; do
	log "building ios-${arch}-maccatalyst"
	# The iOS configuration whose single-architecture target builds this arch.
	if [[ $arch == arm64 ]]; then
		target=MapLibre.dynamic.device
		slice=ios-arm64
	else
		target=MapLibre.dynamic.x86_64
		slice=ios-x86_64-simulator
	fi
	build_slice "$target" "$STAGE/catalyst-$arch" \
		--platform_suffix="maccatalyst-$arch" \
		--override_module=apple_support="$APPLE_SUPPORT" \
		--@build_bazel_apple_support//toolchain:maccatalyst \
		--linkopt=-Wl,-install_name,@rpath/MapLibre.framework/Versions/A/MapLibre
	mv "$STAGE/catalyst-$arch/MapLibre.xcframework/$slice" "$STAGE/catalyst-$arch/slice"
done

log "packaging the Mac Catalyst framework"
cat_src=$STAGE/catalyst-arm64/slice/MapLibre.framework
fw=$STAGE/maccatalyst/MapLibre.framework
mkdir -p "$fw/Versions/A/Resources"
cp -R "$cat_src/Headers" "$cat_src/Modules" "$fw/Versions/A/"
for item in "$cat_src"/*; do
	case ${item##*/} in
	MapLibre | Headers | Modules | Info.plist | Assets.car | _CodeSignature) ;;
	*) cp -R "$item" "$fw/Versions/A/Resources/" ;;
	esac
done
xcrun actool --compile "$fw/Versions/A/Resources" --platform macosx --ui-framework-family uikit \
	--target-device ipad --target-device mac --minimum-deployment-target "$MIN_IOS" \
	--output-format human-readable-text --errors \
	"$SRC/platform/ios/resources/Images.xcassets" >/dev/null
plist=$fw/Versions/A/Resources/Info.plist
cp "$cat_src/Info.plist" "$plist"
plutil -convert xml1 "$plist"
plutil -replace CFBundleSupportedPlatforms -json '["MacOSX"]' "$plist"
plutil -replace DTPlatformName -string macosx "$plist"
plutil -replace DTPlatformVersion -string "$MAC_SDK_VERSION" "$plist"
plutil -replace DTPlatformBuild -string "$MAC_SDK_BUILD" "$plist"
plutil -replace DTSDKBuild -string "$MAC_SDK_BUILD" "$plist"
plutil -replace DTSDKName -string "macosx$MAC_SDK_VERSION" "$plist"
plutil -remove MinimumOSVersion "$plist"
plutil -insert LSMinimumSystemVersion -string "$LS_MINIMUM" "$plist"
plutil -replace UIDeviceFamily -json '[2]' "$plist"
lipo -create -output "$fw/Versions/A/MapLibre" \
	"$STAGE/catalyst-arm64/slice/MapLibre.framework/MapLibre" \
	"$STAGE/catalyst-x86_64/slice/MapLibre.framework/MapLibre"
ln -s A "$fw/Versions/Current"
for item in MapLibre Headers Modules Resources; do
	ln -s "Versions/Current/$item" "$fw/$item"
done

dsym=$STAGE/maccatalyst/MapLibre_ios_maccatalyst.framework.dSYM
src_dsym=$STAGE/catalyst-arm64/slice/dSYMs/MapLibre_ios_device.framework.dSYM
mkdir -p "$dsym/Contents/Resources/DWARF"
cp "$src_dsym/Contents/Info.plist" "$dsym/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.apple.xcode.dsym.MapLibre_ios_maccatalyst.framework.dSYM "$dsym/Contents/Info.plist"
lipo -create -output "$dsym/Contents/Resources/DWARF/MapLibre_ios_maccatalyst" \
	"$src_dsym"/Contents/Resources/DWARF/* \
	"$STAGE"/catalyst-x86_64/slice/dSYMs/*.dSYM/Contents/Resources/DWARF/*

# --- XCFramework -------------------------------------------------------------------

log "assembling the XCFramework"
xcf_args=()
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
	xcf_args+=(-framework "$STAGE/ios/MapLibre.xcframework/$slice/MapLibre.framework")
	for d in "$STAGE/ios/MapLibre.xcframework/$slice"/dSYMs/*.dSYM; do
		xcf_args+=(-debug-symbols "$d")
	done
done
xcf_args+=(-framework "$fw" -debug-symbols "$dsym")
mkdir "$STAGE/out"
xcodebuild -create-xcframework "${xcf_args[@]}" -output "$STAGE/out/MapLibre.xcframework" >/dev/null
cp "$SRC/LICENSE.md" "$STAGE/out/LICENSE.md"

# --- verification ------------------------------------------------------------------

log "verifying slices"
xcf=$STAGE/out/MapLibre.xcframework
# xcodebuild can emit AvailableLibraries in a different order on every run.
# Check SwiftPM's platform selection metadata and stabilize the zip checksum.
xcrun python3 - "$xcf/Info.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
libraries = info["AvailableLibraries"]
libraries.sort(key=lambda lib: lib["LibraryIdentifier"])
expected = ["ios-arm64", "ios-arm64_x86_64-maccatalyst", "ios-arm64_x86_64-simulator"]
if [lib["LibraryIdentifier"] for lib in libraries] != expected:
    sys.exit("Unexpected XCFramework slices")
for lib in libraries:
    identifier = lib["LibraryIdentifier"]
    lib["SupportedArchitectures"].sort()
    parts = [lib["SupportedPlatform"], "_".join(lib["SupportedArchitectures"])]
    if "SupportedPlatformVariant" in lib:
        parts.append(lib["SupportedPlatformVariant"])
    if "-".join(parts) != identifier or lib.get("DebugSymbolsPath") != "dSYMs":
        sys.exit(f"Incorrect XCFramework metadata for {identifier}")
    if not (path.parent / identifier / lib["BinaryPath"]).is_file():
        sys.exit(f"Missing binary for {identifier}")
path.write_bytes(plistlib.dumps(info))
PY
for slice_dir in "$xcf"/*/; do
	binary=${slice_dir}MapLibre.framework/MapLibre
	dwarfs=("${slice_dir}"dSYMs/*.dSYM/Contents/Resources/DWARF/*)
	[[ -f $binary && ${#dwarfs[@]} == 1 && -f ${dwarfs[0]} ]] || die "missing binary or dSYM in $slice_dir"
	case $slice_dir in
		*/ios-arm64/) platform=IOS; archs=(arm64) ;;
		*-simulator/) platform=IOSSIMULATOR; archs=(arm64 x86_64) ;;
		*-maccatalyst/) platform=MACCATALYST; archs=(arm64 x86_64) ;;
		*) die "unexpected slice $slice_dir" ;;
	esac
	uuids=$(dwarfdump --uuid "$binary" | awk '{ print $2, $3 }' | sort)
	symbols=$(dwarfdump --uuid "${dwarfs[0]}" | awk '{ print $2, $3 }' | sort)
	[[ $uuids == "$symbols" && $(wc -l <<<"$uuids") -eq ${#archs[@]} ]] || die "dSYM UUID mismatch: $binary"
	shasum -a 256 "$binary"
	echo "$uuids"
	for arch in "${archs[@]}"; do
		grep -Fq "($arch)" <<<"$uuids" || die "missing UUID: $binary ($arch)"
		build_platform=$(xcrun vtool -arch "$arch" -show-build "$binary" | awk '$1 == "platform" { print $2 }')
		[[ $build_platform == "$platform" ]] || die "wrong platform $build_platform in $binary ($arch)"
		selectors=$(otool -arch "$arch" -v -s __TEXT __objc_methname "$binary" | awk '{ print $NF }')
		for selector in "${PATCH_SELECTORS_PRESENT[@]}"; do
			grep -Fqx -- "$selector" <<<"$selectors" ||
				die "$slice_dir ($arch) lacks patch selector $selector"
		done
		for selector in "${PATCH_SELECTORS_ABSENT[@]}"; do
			! grep -Fqx -- "$selector" <<<"$selectors" ||
				die "$slice_dir ($arch) still has $selector"
		done
		# The matching dSYM retains text symbols stripped from the shipping binary.
		nm -arch "$arch" -U "${dwarfs[0]}" | awk '$2 == "t" || $2 == "T" { print $3 }' |
			xcrun c++filt >"$STAGE/functions"
		for symbol in "${PATCH_FUNCTIONS[@]}"; do
			grep -Fq -- "$symbol" "$STAGE/functions" ||
				die "$slice_dir ($arch) lacks patch function $symbol"
		done
		log "$platform ($arch): verified selectors and prepared-scene functions"
	done
done

# --- archive -----------------------------------------------------------------------

log "zipping"
(
	cd "$STAGE/out"
	find . -exec touch -h -t 198001010000 {} +
	find MapLibre.xcframework LICENSE.md | sort | zip -q -X -y "$STAGE/$ZIP_NAME" -@
)
checksum=$(cd "$REPO_ROOT" && swift package --scratch-path "$STAGE/swift" compute-checksum "$STAGE/$ZIP_NAME")
mv "$STAGE/$ZIP_NAME" "$OUTPUT_DIR/$ZIP_NAME"
echo "$checksum" >"$OUTPUT_DIR/$ZIP_NAME.checksum"
log "$OUTPUT_DIR/$ZIP_NAME"
log "checksum $checksum"
