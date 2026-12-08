#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRAMEWORK_DEST="$ROOT_DIR/iosApp/Frameworks/UPCPocketKit.xcframework"
STAMP_FILE="$ROOT_DIR/iosApp/Frameworks/.upcpocketkit-stamp"
DEFAULT_RELEASE_FRAMEWORK="$ROOT_DIR/shared/build/XCFrameworks/release/UPCPocketKit.xcframework"

BUILD_FRAMEWORK=0
ALLOW_PREBUILT=0
SKIP_XCODEGEN=0
FROM_PATH=""

usage() {
    cat <<'EOF'
Usage: scripts/prepare-ios.sh [--build | --from <path> | --allow-prebuilt] [--skip-xcodegen]

Options:
  --build           Build shared Release XCFramework with Gradle and stage it.
  --from <path>     Stage an existing XCFramework directory into iosApp/Frameworks/.
  --allow-prebuilt  Accept an existing staged XCFramework (e.g. downloaded from CI)
                    without matching local shared/ source SHA-256.
  --skip-xcodegen   Stage/verify framework only without running xcodegen generate.
  -h, --help        Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --build)
            BUILD_FRAMEWORK=1
            shift
            ;;
        --from)
            if [[ $# -lt 2 ]]; then
                echo "Error: --from requires a path argument" >&2
                exit 2
            fi
            FROM_PATH="$2"
            shift 2
            ;;
        --allow-prebuilt)
            ALLOW_PREBUILT=1
            shift
            ;;
        --skip-xcodegen)
            SKIP_XCODEGEN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown argument '$1'" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$BUILD_FRAMEWORK" -eq 1 && -n "$FROM_PATH" ]]; then
    echo "Error: --build and --from cannot be combined" >&2
    exit 2
fi

compute_source_sha() {
    (
        cd "$ROOT_DIR"
        {
            find shared/src -type f
            for f in shared/build.gradle.kts gradle/libs.versions.toml settings.gradle.kts build.gradle.kts; do
                if [[ -f "$f" ]]; then
                    echo "$f"
                fi
            done
        } | LC_ALL=C sort | while IFS= read -r file; do
            shasum -a 256 "$file"
        done | shasum -a 256 | awk '{print $1}'
    )
}

verify_framework_slices() {
    local fw_dir="$1"
    local device_bin="$fw_dir/ios-arm64/UPCPocketKit.framework/UPCPocketKit"
    local sim_bin="$fw_dir/ios-arm64_x86_64-simulator/UPCPocketKit.framework/UPCPocketKit"

    if [[ ! -f "$fw_dir/Info.plist" ]]; then
        echo "Error: missing Info.plist in XCFramework at $fw_dir" >&2
        exit 1
    fi
    if [[ ! -f "$device_bin" || ! -f "$sim_bin" ]]; then
        echo "Error: missing device or simulator binary slice in $fw_dir" >&2
        exit 1
    fi
    xcrun lipo "$device_bin" -verify_arch arm64
    xcrun lipo "$sim_bin" -verify_arch arm64
    xcrun lipo "$sim_bin" -verify_arch x86_64
}

compute_framework_sha() {
    local fw_dir="$1"
    {
        shasum -a 256 "$fw_dir/Info.plist"
        shasum -a 256 "$fw_dir/ios-arm64/UPCPocketKit.framework/UPCPocketKit"
        shasum -a 256 "$fw_dir/ios-arm64_x86_64-simulator/UPCPocketKit.framework/UPCPocketKit"
    } | shasum -a 256 | awk '{print $1}'
}

stage_framework() {
    local src="$1"
    if [[ ! -d "$src" ]]; then
        echo "Error: XCFramework source directory not found: $src" >&2
        exit 1
    fi
    verify_framework_slices "$src"
    mkdir -p "$ROOT_DIR/iosApp/Frameworks"
    rm -rf "$FRAMEWORK_DEST"
    ditto "$src" "$FRAMEWORK_DEST"
}

write_stamp() {
    local source_sha="$1"
    local fw_sha="$2"
    local mode="$3"
    local git_head xcode_ver built_at
    git_head="$(git -C "$ROOT_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
    xcode_ver="$(xcodebuild -version 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g; s/ *$//')"
    built_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    cat > "$STAMP_FILE" <<EOF
source_sha256=$source_sha
framework_sha256=$fw_sha
mode=$mode
git_head=$git_head
xcode_version=$xcode_ver
built_at_utc=$built_at
EOF
}

if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "Error: xcodebuild not found in PATH" >&2
    exit 1
fi

CURRENT_SOURCE_SHA="$(compute_source_sha)"

if [[ "$BUILD_FRAMEWORK" -eq 1 ]]; then
    echo "Building UPCPocketKit Release XCFramework..."
    (
        cd "$ROOT_DIR"
        ./gradlew :shared:assembleUPCPocketKitReleaseXCFramework \
            -Pupcpocket.edition=publicOss -Pupcpocket.privateOverlayDir= \
            --no-daemon --max-workers=1 -Dorg.gradle.jvmargs=-Xmx4g
    )
    stage_framework "$DEFAULT_RELEASE_FRAMEWORK"
    FW_SHA="$(compute_framework_sha "$FRAMEWORK_DEST")"
    write_stamp "$CURRENT_SOURCE_SHA" "$FW_SHA" "local-build"
elif [[ -n "$FROM_PATH" ]]; then
    SRC_ABS="$(cd "$ROOT_DIR" && cd "$(dirname "$FROM_PATH")" && pwd)/$(basename "$FROM_PATH")"
    echo "Staging UPCPocketKit XCFramework from $SRC_ABS..."
    stage_framework "$SRC_ABS"
    FW_SHA="$(compute_framework_sha "$FRAMEWORK_DEST")"
    write_stamp "$CURRENT_SOURCE_SHA" "$FW_SHA" "staged-from"
else
    if [[ ! -d "$FRAMEWORK_DEST" ]]; then
        echo "Error: staged XCFramework missing at $FRAMEWORK_DEST" >&2
        echo "Run './scripts/prepare-ios.sh --build' or './scripts/prepare-ios.sh --from <path>'." >&2
        exit 1
    fi
    verify_framework_slices "$FRAMEWORK_DEST"
    if [[ "$ALLOW_PREBUILT" -eq 1 ]]; then
        FW_SHA="$(compute_framework_sha "$FRAMEWORK_DEST")"
        echo "Using prebuilt XCFramework (framework_sha256=$FW_SHA)"
    else
        if [[ ! -f "$STAMP_FILE" ]]; then
            echo "Error: missing freshness stamp at $STAMP_FILE." >&2
            echo "The staged UPCPocketKit.xcframework may be stale. Run './scripts/prepare-ios.sh --build' (or pass --allow-prebuilt if using a CI artifact)." >&2
            exit 1
        fi
        STAMP_SOURCE_SHA="$(awk -F= '$1=="source_sha256"{print $2}' "$STAMP_FILE")"
        if [[ "$STAMP_SOURCE_SHA" != "$CURRENT_SOURCE_SHA" ]]; then
            echo "Error: staged UPCPocketKit.xcframework is STALE (stamp=$STAMP_SOURCE_SHA, current=$CURRENT_SOURCE_SHA)." >&2
            echo "Run './scripts/prepare-ios.sh --build' to rebuild UPCPocketKit, or pass --allow-prebuilt for CI downloads." >&2
            exit 1
        fi
        FW_SHA="$(compute_framework_sha "$FRAMEWORK_DEST")"
        echo "Verified fresh UPCPocketKit.xcframework (source_sha256=$CURRENT_SOURCE_SHA, framework_sha256=$FW_SHA)"
    fi
fi

if [[ "$SKIP_XCODEGEN" -eq 0 ]]; then
    if ! command -v xcodegen >/dev/null 2>&1; then
        echo "Error: xcodegen not found. Install via 'brew install xcodegen'." >&2
        exit 1
    fi
    echo "XcodeGen $(xcodegen --version)"
    (cd "$ROOT_DIR/iosApp" && xcodegen generate)
fi

echo "iOS preparation complete."
